import Foundation
import Combine

final class PiChatAdapter: ChatAdapterState, ChatContextAdapter, ChatDeliveryAdapter, AgentApprovalAdapter {
    private let approvals = ApprovalQueue()
    var state: ChatAdapterState { self }
    private var syncReply: ((Result<[ChatLine], Error>) -> Void)?
    private var syncExpected: [ChatLine] = []
    private var lastIssue: String?, receivedText = false
    static func providerIssue(_ raw: String?) -> String {
        let reason = AgentFailureReason.classify(raw) ?? .unknown
        // Keep the common HTTP codes in the in-window diagnostic; desktop notices use the fixed summary.
        if reason == .unavailable, raw?.range(of: #"\b503\b"#, options: .regularExpression) != nil { return "模型服务暂不可用（HTTP 503）" }
        if reason == .rateLimit, raw?.range(of: #"\b429\b"#, options: .regularExpression) != nil { return "模型请求受限（HTTP 429）" }
        return reason.summary
    }
    public let root: URL
    private let environment: [String: String]
    public var archive: SessionArchive { SessionArchive(root: root) }
    @Published public private(set) var currentSessionFile: URL?
    private struct Delivery { let line: ChatLine; let complete: (Bool) -> Void }
    private var deliveries: [Delivery] = [], inFlight: Delivery?, receivedDelivery = false
    private var bridgeToken = "", bridgeReady = false, syncReady = false
    private var deferredPrompt: (line: ChatLine, wire: String, activityID: UUID?)?
    private var child: PiChild?, generation = UUID(), pending = [String: String]()
    private var blocks = [Int: String](), activeRow: Int?, shutdownCallback: (() -> Void)?
    public init(root: URL = Configuration.defaultRoot, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.root = root; self.environment = environment
    }

    func open(_ target: URL) throws {
        guard phase == .offline else { throw ChatFailure("Pi 已连接。") }
        generation = UUID(); let key = generation
        pending.removeAll(); notice = nil; phase = .connecting; activeRow = nil; streamingReplyID = nil; blocks.removeAll()
        bridgeReady = false; bridgeToken = UUID().uuidString
        do {
            let config = try Configuration.prepare(at: root)
            let peer = try PiChild(config.launch(root: root, environment: environment, sessionFile: target, bridgeToken: bridgeToken))
            try peer.start(record: { [weak self] event in
                guard let self, self.generation == key else { return }; self.receive(event)
            }, failure: { [weak self] text in
                guard let self, self.generation == key else { return }; self.fail(text)
            }, exit: { [weak self] note in
                guard let self, self.generation == key else { return }
                if self.shutdownCallback == nil, self.phase == .generating || self.deferredPrompt != nil {
                    self.reportFailedTurn(self.lastIssue ?? note)
                }
                self.child = nil; self.notice = note; self.resetDeliveryConnection(); self.phase = .offline
                if let done = self.shutdownCallback { self.shutdownCallback = nil; done() }
            })
            child = peer; command("get_commands")
        } catch { fail(error.localizedDescription) }
    }
    private func resetDeliveryConnection() {
        // An in-flight write may already have reached pi. Never resend it blindly.
        bridgeReady = false; streamingReplyID = nil
        approvals.reset(); approval = nil
        let undelivered = (inFlight.map { [$0] } ?? []) + deliveries
        inFlight = nil; deliveries.removeAll(); receivedDelivery = false; managingDelivery = false
        deferredPrompt = nil
        finishSync(false)
        undelivered.forEach { $0.complete(false) }
    }
    private func fail(_ text: String) {
        if phase == .generating || deferredPrompt != nil { reportFailedTurn(lastIssue ?? text) }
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
        var line = line; line.sentAt = Date()
        progress = "等待模型"; lastIssue = nil; receivedText = false
        submittedPrompt.send(activityID)
        lines.append(line); phase = .generating; notice = nil
        command("prompt", fields: ["message": wire])
    }
    public func abort() {
        guard phase == .generating else { return }
        phase = .stopping; approvals.reset(deny: true); approval = nil; command("abort")
    }

    func answerApproval(_ id: UUID, allow: Bool) {
        guard phase == .generating else { return }
        approvals.answer(id, allow: allow); approval = approvals.current
    }

    private func extensionUI(_ obj: Object) {
        guard let id = obj["id"] as? String, let method = obj["method"] as? String else { return }
        guard ["confirm", "select", "input", "editor"].contains(method) else { return }
        let send: (Object) -> Void = { [weak self] fields in
            guard let self, let child = self.child else { return }
            var response = fields; response["type"] = "extension_ui_response"; response["id"] = id
            do { try child.send(response) { [weak self] in self?.fail($0) } }
            catch { self.fail(error.localizedDescription) }
        }
        guard phase == .generating, method == "confirm" else { send(["cancelled": true]); return }
        let title = String((obj["title"] as? String ?? "Pi 请求确认").prefix(120))
        approvals.enqueue(key: id, title: title, details: obj["message"] as? String ?? "") { send(["confirmed": $0]) }
        approval = approvals.current
        if let ms = obj["timeout"] as? Double, ms.isFinite, ms > 0 {
            let key = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + min(ms / 1000, 86_400)) { [weak self] in
                guard let self, self.generation == key else { return }
                self.approvals.resolve(key: id); self.approval = self.approvals.current
            }
        }
    }

    func reconcile(_ transcript: [ChatLine], completion: @escaping (Result<[ChatLine], Error>) -> Void) {
        guard let file = currentSessionFile else { completion(.failure(ChatFailure("Pi 未就绪。"))); return }
        do {
            let native = try archive.nativePreview(SavedConversation(file: file, updatedAt: .distantPast))
            guard zip(native, transcript).allSatisfy({ $0.matchesContext($1) }) else {
                throw ChatFailure("Pi 会话与本地聊天记录不一致；未覆盖原会话。")
            }
            if native.count >= transcript.count {
                completion(.success(transcript + native.dropFirst(transcript.count)))
                return
            }
            let suffix = transcript.dropFirst(native.count)
            guard syncReady else { throw ChatFailure("当前 Pi 不支持跨后端接续。") }
            let encoder = JSONEncoder()
            let messages = try JSONSerialization.jsonObject(with: encoder.encode(Array(suffix)))
            let payload = try JSONSerialization.data(withJSONObject: ["token": bridgeToken, "messages": messages])
            guard payload.count <= 2_000_000 else { throw ChatFailure("会话超出本次同步上限，未截断历史。") }
            syncExpected = transcript; syncReply = completion
            command("prompt", fields: ["message": "/bubble-sync-context " + String(decoding: payload, as: UTF8.self)], tracking: "sync_context")
        } catch { completion(.failure(error)) }
    }

    private func finishSync(_ ok: Bool) {
        let reply = syncReply, expected = syncExpected; syncReply = nil; syncExpected = []
        guard let reply else { return }
        if ok, let file = currentSessionFile,
           let saved = try? archive.nativePreview(SavedConversation(file: file, updatedAt: .distantPast)),
           saved.count == expected.count, zip(saved, expected).allSatisfy({ $0.matchesContext($1) }) {
            reply(.success(expected))
        } else { reply(.failure(ChatFailure("Pi 上下文同步未确认，未自动重发。"))) }
    }

    /// Calls completion once; only pi-confirmed deliveries are part of the model context.
    public func recordDelivery(_ text: String, source: ActivityMessage.Source, id: UUID, at date: Date, completion: @escaping (Bool) -> Void) {
        let body = String(text.prefix(2_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        if phase == .ready, lines.contains(where: { $0.id == id && $0.source == source && $0.text == body }) { completion(true); return }
        guard bridgeReady, phase != .offline, phase != .connecting, child != nil, !body.isEmpty,
              deliveries.count < 12 else { completion(false); return }
        deliveries.append(Delivery(line: ChatLine("assistant", body, source: source, id: id, sentAt: date), complete: completion))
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
        var payload: Object = ["token": bridgeToken, "id": delivery.line.id.uuidString, "source": source.rawValue, "text": delivery.line.text]
        if let sentAt = delivery.line.sentAt { payload["sentAtMs"] = sentAt.timeIntervalSince1970 * 1000 }
        guard let json = try? JSONSerialization.data(withJSONObject: payload) else { finishDelivery(false); return }
        command("prompt", fields: ["message": "/bubble-record-delivery " + String(decoding: json, as: UTF8.self)], tracking: "record_delivery")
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
        approvals.reset(); approval = nil
        shutdownCallback = completion; child.close()
    }
    private func render(_ text: String, final: Bool = false) {
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            receivedText = true; progress = "回复中"; notice = nil; lastIssue = nil
        }
        if let activeRow { lines[activeRow].text = text }
        else if !text.isEmpty {
            let line = ChatLine("assistant", text, sentAt: Date())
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
                case "sync_context": finishSync(false)
                case "get_commands": fail("Pi 未确认可用的会话桥接命令。")
                case "get_messages", "get_state": fail(reason)
                case "switch_session": notice = "未能切换会话。"; command("get_commands")
                case "abort": notice = reason; phase = .generating
                case "prompt":
                    let cause = Self.providerIssue(reason)
                    notice = cause; reportFailedTurn(cause); resumeMessaging()
                default: notice = reason; resumeMessaging()
                }
                return
            }
            switch name {
            case "get_commands":
                bridgeReady = (data["commands"] as? [Object] ?? []).contains {
                    $0["name"] as? String == "bubble-record-delivery" && $0["source"] as? String == "extension"
                }
                syncReady = (data["commands"] as? [Object] ?? []).contains { $0["name"] as? String == "bubble-sync-context" && $0["source"] as? String == "extension" }
                guard bridgeReady, syncReady else { fail("Pi 未加载 Bubble Chat 会话桥接，无法建立连接。"); return }
                command("get_state")
            case "get_state":
                guard let path = data["sessionFile"] as? String,
                      let file = archive.validFile(URL(fileURLWithPath: path)) else { fail("pi 没有打开有效的 Bubble Chat 会话。"); return }
                currentSessionFile = file
                activeRow = nil; blocks.removeAll(); command("get_messages")
            case "get_messages":
                lines = (data["messages"] as? [Object] ?? []).compactMap { ChatLine.fromPi($0) }
                resumeMessaging()
            case "switch_session":
                if data["cancelled"] as? Bool == true { notice = "会话切换已取消。" }
                command("get_commands")
            case "record_delivery": finishDelivery(receivedDelivery && data["disposition"] as? String == "handled")
            case "sync_context": finishSync(data["disposition"] as? String == "handled")
            case "prompt": if data["disposition"] as? String == "handled" { resumeMessaging() }
            case "abort": if phase == .stopping { notice = "已停止生成。"; resumeMessaging() }
            default: break
            }
        case let .delivery(line):
            if let expected = inFlight?.line, expected.matchesContext(line) { receivedDelivery = true }
        case .start: blocks = [:]; activeRow = nil // retain the previous failure during backoff until real output arrives
        case let .delta(i, part): blocks[i, default: ""] += part; render(blocks.keys.sorted().compactMap { blocks[$0] }.joined(separator: "\n"))
        case let .blockEnd(i, text): blocks[i] = text; render(blocks.keys.sorted().compactMap { blocks[$0] }.joined(separator: "\n"))
        case let .final(text, reason, error, timestamp):
            render(text, final: true)
            if let activeRow, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let sentAt = ChatLine.piDate(timestamp) { lines[activeRow].sentAt = sentAt }
                lines[activeRow].unreadKey = ChatLine.replyKey(text, timestamp: timestamp) ?? lines[activeRow].id.uuidString
                if reason != "error", reason != "aborted", phase != .stopping { completedReply.send(lines[activeRow]) }
            }
            activeRow = nil; streamingReplyID = nil; blocks = [:]
            if reason == "error" { let cause = Self.providerIssue(error); lastIssue = cause; notice = cause }
            if reason == "length" { notice = "已达到模型的回复长度上限。" }
        case let .retry(attempt, maximum, delay, error):
            let cause = lastIssue ?? Self.providerIssue(error); lastIssue = cause; progress = "重试中"
            let count = attempt.map { "第 \($0)" + (maximum.map { "/\($0)" } ?? "") + " 次重试" } ?? "正在重试"
            let when = delay.map { "，约 \(Int(ceil(Double(max(0, $0)) / 1000))) 秒后再试" } ?? ""
            notice = "\(cause) · \(count)\(when)"
        case let .retryFailed(error):
            lastIssue = lastIssue ?? Self.providerIssue(error)
        case let .extensionUI(fields): extensionUI(fields)
        case let .settled(aborted):
            approvals.reset(); approval = nil
            if aborted || phase == .stopping { notice = "已停止生成。" }
            else if phase == .generating, let cause = lastIssue {
                notice = "\(cause)。本次未完成，请稍后重试或换一个可用模型。"
                reportFailedTurn(cause)
            } else if !receivedText && phase == .generating {
                let reason = AgentFailureReason.noReply.summary
                notice = reason; reportFailedTurn(reason)
            }
            if phase == .generating || phase == .stopping { resumeMessaging() }
        case .ignored: break
        }
    }
}
