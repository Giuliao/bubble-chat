import Foundation
import Combine

public final class ChatSession: ObservableObject {
    public enum Phase: Equatable { case offline, connecting, ready, generating, stopping }
    @Published public private(set) var phase: Phase = .offline
    @Published public private(set) var lines: [ChatLine] = []
    @Published public private(set) var notice: String?
    @Published public private(set) var streamingReplyID: UUID?
    // Live assistant text only: restoring history and echoing a prompt never emit a desktop bubble.
    public let liveOutput = PassthroughSubject<(id: UUID, text: String, final: Bool), Never>()
    public let desktopStatus = PassthroughSubject<String, Never>()
    public let completedReply = PassthroughSubject<ChatLine, Never>()
    public let submittedPrompt = PassthroughSubject<UUID?, Never>()
    public let removedSession = PassthroughSubject<String, Never>()
    @Published public private(set) var progress = "等待模型"
    private var lastIssue: String?, lastStatus: String?, receivedText = false
    private func warn(_ reason: String) {
        notice = reason
        guard lastStatus != reason else { return }; lastStatus = reason
        desktopStatus.send("状态：" + reason)
    }
    static func providerIssue(_ raw: String?) -> String {
        let s = (raw ?? "").lowercased()
        if s.contains("503") { return "模型服务暂不可用（HTTP 503）" }
        if s.contains("429") { return "模型请求受限（HTTP 429）" }
        if s.contains("401") || s.contains("403") || s.contains("api key") { return "模型认证或权限不足，请检查 pi 登录态" }
        if s.contains("timeout") || s.contains("timed out") { return "模型连接超时" }
        if s.contains("network") || s.contains("connection") || s.contains("fetch failed") { return "无法连接模型服务" }
        return "模型请求失败，请检查 pi 模型和服务状态"
    }
    public let root: URL
    private let environment: [String: String]
    public var archive: SessionArchive { SessionArchive(root: root) }
    @Published public private(set) var currentSessionFile: URL?
    @Published public private(set) var managingDelivery = false
    public var canChangeSession: Bool { phase == .ready && !managingDelivery }
    private struct Delivery { let line: ChatLine; let complete: (Bool) -> Void }
    private var deliveries: [Delivery] = [], inFlight: Delivery?, receivedDelivery = false
    private var bridgeToken = "", bridgeReady = false
    private var deferredPrompt: (line: ChatLine, wire: String, activityID: UUID?)?
    private var child: PiChild?, generation = UUID(), pending = [String: String]()
    private var blocks = [Int: String](), activeRow: Int?, shutdownCallback: (() -> Void)?
    public init(root: URL = Configuration.defaultRoot, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.root = root; self.environment = environment
    }

    public func connect() {
        guard phase == .offline else { return }
        generation = UUID(); let key = generation
        pending.removeAll(); notice = nil; phase = .connecting; activeRow = nil; streamingReplyID = nil; blocks.removeAll()
        bridgeReady = false; bridgeToken = UUID().uuidString
        do {
            let config = try Configuration.prepare(at: root)
            let target: URL
            if let saved = archive.savedActive() { target = saved }
            else if let first = try archive.list().first { target = first.file }
            else { target = try archive.makeEmpty() }
            let peer = try PiChild(config.launch(root: root, environment: environment, sessionFile: target, bridgeToken: bridgeToken))
            try peer.start(record: { [weak self] event in
                guard let self, self.generation == key else { return }; self.receive(event)
            }, failure: { [weak self] text in
                guard let self, self.generation == key else { return }; self.fail(text)
            }, exit: { [weak self] note in
                guard let self, self.generation == key else { return }
                self.child = nil; self.resetDeliveryConnection(); self.phase = .offline
                if let done = self.shutdownCallback { self.shutdownCallback = nil; done() } else { self.notice = note }
            })
            child = peer; command("get_commands")
        } catch { fail(error.localizedDescription) }
    }
    private func resetDeliveryConnection() {
        // An in-flight write may already have reached pi. Never resend it blindly.
        bridgeReady = false; streamingReplyID = nil
        let undelivered = (inFlight.map { [$0] } ?? []) + deliveries
        inFlight = nil; deliveries.removeAll(); receivedDelivery = false; managingDelivery = false
        deferredPrompt = nil
        undelivered.forEach { $0.complete(false) }
    }
    private func fail(_ text: String) {
        generation = UUID(); child?.close(); child = nil; resetDeliveryConnection(); phase = .offline; notice = text
        let done = shutdownCallback; shutdownCallback = nil; done?()
    }
    private func command(_ name: String, fields: Object = [:], tracking: String? = nil) {
        guard let child else { return }
        let id = UUID().uuidString, key = generation
        var obj = fields; obj["id"] = id; obj["type"] = name
        pending[id] = tracking ?? name
        do { try child.send(obj) { [weak self] text in if self?.generation == key { self?.fail(text) } } }
        catch { fail(error.localizedDescription); return }
        // These are acknowledgments, not deadlines for model generation.
        DispatchQueue.main.asyncAfter(deadline: .now() + (name == "abort" ? 30 : 20)) { [weak self] in
            guard let self, self.generation == key, self.pending[id] != nil else { return }
            self.fail("pi 未响应 \(name)。请检查配置或重新连接。")
        }
    }
    @discardableResult public func send(_ input: String, replyingTo message: ActivityMessage? = nil) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .ready, child != nil, deferredPrompt == nil, !text.isEmpty else { return false }
        let quote = message.flatMap { $0.source == .conversation ? String($0.text.prefix(120)) : nil }
        let wire = ChatLine.userPrompt(text, quote: quote)
        let line = ChatLine("user", text, quote: quote)
        if managingDelivery { deferredPrompt = (line, wire, message?.id) }
        else { sendPrompt(line, wire: wire, activityID: message?.id) }
        return true
    }
    private func sendPrompt(_ line: ChatLine, wire: String, activityID: UUID?) {
        progress = "等待模型"; lastIssue = nil; lastStatus = nil; receivedText = false
        submittedPrompt.send(activityID)
        lines.append(line); phase = .generating; notice = nil
        command("prompt", fields: ["message": wire])
    }
    public func abort() { guard phase == .generating else { return }; phase = .stopping; command("abort") }

    public func newSession() {
        guard canChangeSession else { return }
        do { try switchTo(archive.makeEmpty()) }
        catch { notice = "无法新建会话：\(error.localizedDescription)" }
    }
    public func resume(_ conversation: SavedConversation) {
        guard canChangeSession else { return }
        do { try switchTo(conversation.file) }
        catch { notice = "无法切换会话：\(error.localizedDescription)" }
    }
    public func canTrashHistory(_ conversation: SavedConversation) -> Bool {
        (phase == .offline || canChangeSession) && conversation.file != currentSessionFile
    }
    public func trashHistory(_ conversation: SavedConversation) throws {
        guard canTrashHistory(conversation) else { throw ChatFailure("不能删除当前或正在切换的会话。") }
        try archive.trash(conversation, protecting: currentSessionFile)
        removedSession.send(conversation.file.lastPathComponent)
    }

    private func switchTo(_ file: URL) throws {
        guard let target = archive.validFile(file) else { throw ChatFailure("会话文件不可用。") }
        guard target != currentSessionFile else { return }
        phase = .connecting; notice = nil
        command("switch_session", fields: ["sessionPath": target.path])
    }

    /// Calls completion once; only pi-confirmed deliveries are part of the model context.
    public func recordDelivery(_ text: String, source: ActivityMessage.Source, id: UUID, completion: @escaping (Bool) -> Void) {
        let body = String(text.prefix(2_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        if phase == .ready, lines.contains(where: { $0.id == id && $0.source == source && $0.text == body }) { completion(true); return }
        guard bridgeReady, phase != .offline, phase != .connecting, child != nil, !body.isEmpty,
              deliveries.count < 12 else { completion(false); return }
        deliveries.append(Delivery(line: ChatLine("assistant", body, source: source, id: id), complete: completion))
        pumpDeliveries()
    }
    private func pumpDeliveries() {
        guard phase == .ready, inFlight == nil else { return }
        guard !deliveries.isEmpty else {
            if let prompt = deferredPrompt {
                deferredPrompt = nil; sendPrompt(prompt.line, wire: prompt.wire, activityID: prompt.activityID)
            }
            managingDelivery = false
            return
        }
        managingDelivery = true
        let delivery = deliveries.removeFirst(); inFlight = delivery; receivedDelivery = false
        guard let source = delivery.line.source else { finishDelivery(false); return }
        let payload: Object = ["token": bridgeToken, "id": delivery.line.id.uuidString, "source": source.rawValue, "text": delivery.line.text]
        guard let json = try? JSONSerialization.data(withJSONObject: payload) else { finishDelivery(false); return }
        command("prompt", fields: ["message": "/buble-record-delivery " + String(decoding: json, as: UTF8.self)], tracking: "record_delivery")
    }
    private func finishDelivery(_ success: Bool) {
        guard let delivery = inFlight else { return }
        inFlight = nil; receivedDelivery = false
        if success { lines.append(delivery.line) }
        delivery.complete(success)
        pumpDeliveries()
    }
    private func resumeMessaging() {
        // Lock out a switch before observers see ready if deliveries are waiting.
        if !deliveries.isEmpty { managingDelivery = true }
        phase = .ready
        pumpDeliveries()
    }
    public func close(_ completion: @escaping () -> Void) {
        guard let child else { completion(); return }
        shutdownCallback = completion; child.close()
    }
    private func render(_ text: String, final: Bool = false) {
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            receivedText = true; progress = "回复中"; notice = nil; lastIssue = nil
        }
        if let activeRow { lines[activeRow].text = text }
        else if !text.isEmpty {
            let line = ChatLine("assistant", text)
            activeRow = lines.count; streamingReplyID = line.id; lines.append(line)
        }
        if let activeRow { liveOutput.send((lines[activeRow].id, text, final)) }
    }
    private func receive(_ event: WireEvent) {
        switch event {
        case let .response(id, ok, error, data):
            guard let name = pending.removeValue(forKey: id) else { return }
            if !ok {
                let reason = error ?? "pi 拒绝了 \(name)。"
                switch name {
                case "record_delivery": finishDelivery(false)
                case "get_commands": bridgeReady = false; command("get_state")
                case "get_messages", "get_state": fail(reason)
                case "switch_session": notice = "未能切换会话。"; command("get_commands")
                case "abort": notice = reason; phase = .generating
                default: notice = reason; resumeMessaging()
                }
                return
            }
            switch name {
            case "get_commands":
                bridgeReady = (data["commands"] as? [Object] ?? []).contains {
                    $0["name"] as? String == "buble-record-delivery" && $0["source"] as? String == "extension"
                }
                command("get_state")
            case "get_state":
                guard let path = data["sessionFile"] as? String,
                      let file = archive.validFile(URL(fileURLWithPath: path)) else { fail("pi 没有打开有效的 Buble Chat 会话。"); return }
                currentSessionFile = file
                do { try archive.remember(file) }
                catch { notice = "无法保存当前会话位置，重启后可能需要手动切回。" }
                activeRow = nil; blocks.removeAll(); command("get_messages")
            case "get_messages":
                lines = (data["messages"] as? [Object] ?? []).compactMap(ChatLine.fromPi)
                resumeMessaging()
            case "switch_session":
                if data["cancelled"] as? Bool == true { notice = "会话切换已取消。" }
                command("get_commands")
            case "record_delivery": finishDelivery(receivedDelivery && data["disposition"] as? String == "handled")
            case "prompt": if data["disposition"] as? String == "handled" { resumeMessaging() }
            case "abort": if phase == .stopping { notice = "已停止生成。"; resumeMessaging() }
            default: break
            }
        case let .delivery(line):
            if inFlight?.line == line { receivedDelivery = true }
        case .start: blocks = [:]; activeRow = nil // retain the previous failure during backoff until real output arrives
        case let .delta(i, part): blocks[i, default: ""] += part; render(blocks.keys.sorted().compactMap { blocks[$0] }.joined(separator: "\n"))
        case let .blockEnd(i, text): blocks[i] = text; render(blocks.keys.sorted().compactMap { blocks[$0] }.joined(separator: "\n"))
        case let .final(text, reason, error, timestamp):
            render(text, final: true)
            if let activeRow, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines[activeRow].unreadKey = ChatLine.replyKey(text, timestamp: timestamp) ?? lines[activeRow].id.uuidString
                completedReply.send(lines[activeRow])
            }
            activeRow = nil; streamingReplyID = nil; blocks = [:]
            if reason == "error" { let cause = Self.providerIssue(error); lastIssue = cause; warn(cause) }
            if reason == "length" { notice = "已达到模型的回复长度上限。" }
        case let .retry(attempt, maximum, delay, error):
            let cause = lastIssue ?? Self.providerIssue(error); lastIssue = cause; progress = "重试中"
            let count = attempt.map { "第 \($0)" + (maximum.map { "/\($0)" } ?? "") + " 次重试" } ?? "正在重试"
            let when = delay.map { "，约 \(Int(ceil(Double(max(0, $0)) / 1000))) 秒后再试" } ?? ""
            warn("\(cause) · \(count)\(when)")
        case let .retryFailed(error):
            lastIssue = lastIssue ?? Self.providerIssue(error)
        case let .settled(aborted):
            if aborted || phase == .stopping { notice = "已停止生成。" }
            else if let cause = lastIssue { warn("\(cause)。本次未完成，请稍后重试或换一个可用模型。") }
            else if !receivedText && phase == .generating { warn("本次请求已结束，但模型没有返回可显示的文字。") }
            if phase == .generating || phase == .stopping { resumeMessaging() }
        case .ignored: break
        }
    }
}
