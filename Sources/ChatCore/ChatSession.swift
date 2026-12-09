import Foundation
import Combine

public final class ChatSession: ObservableObject {
    public enum Phase: Equatable { case offline, connecting, ready, generating, stopping }
    @Published public private(set) var phase: Phase = .offline
    @Published public private(set) var lines: [ChatLine] = []
    @Published public private(set) var notice: String?
    // Live assistant text only: restoring history and echoing a prompt never emit a desktop bubble.
    public let liveOutput = PassthroughSubject<(id: UUID, text: String, final: Bool), Never>()
    public let desktopStatus = PassthroughSubject<String, Never>()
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
    private var child: PiChild?, generation = UUID(), pending = [String: String]()
    private var blocks = [Int: String](), activeRow: Int?, shutdownCallback: (() -> Void)?
    public init(root: URL = Configuration.defaultRoot, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.root = root; self.environment = environment
    }

    public func connect() {
        guard phase == .offline else { return }
        generation = UUID(); let key = generation
        pending.removeAll(); notice = nil; phase = .connecting; activeRow = nil; blocks.removeAll()
        do {
            let config = try Configuration.prepare(at: root)
            let peer = try PiChild(config.launch(root: root, environment: environment))
            try peer.start(record: { [weak self] event in
                guard let self, self.generation == key else { return }; self.receive(event)
            }, failure: { [weak self] text in
                guard let self, self.generation == key else { return }; self.fail(text)
            }, exit: { [weak self] note in
                guard let self, self.generation == key else { return }
                self.child = nil; self.phase = .offline
                if let done = self.shutdownCallback { self.shutdownCallback = nil; done() } else { self.notice = note }
            })
            child = peer; command("get_messages")
        } catch { fail(error.localizedDescription) }
    }
    private func fail(_ text: String) {
        generation = UUID(); child?.close(); child = nil; phase = .offline; notice = text
        let done = shutdownCallback; shutdownCallback = nil; done?()
    }
    private func command(_ name: String, message: String? = nil) {
        guard let child else { return }
        let id = UUID().uuidString, key = generation
        var obj: Object = ["id": id, "type": name]; if let message { obj["message"] = message }
        pending[id] = name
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
        guard phase == .ready, child != nil, !text.isEmpty else { return false }
        let quote = message.flatMap { $0.source == .conversation ? String($0.text.prefix(120)) : nil }
        let wire = ChatLine.userPrompt(text, quote: quote)
        progress = "等待模型"; lastIssue = nil; lastStatus = nil; receivedText = false
        lines.append(ChatLine("user", text, quote: quote)); phase = .generating; notice = nil; command("prompt", message: wire)
        return true
    }
    public func abort() { guard phase == .generating else { return }; phase = .stopping; command("abort") }
    public func newSession() { guard phase == .ready else { return }; phase = .connecting; notice = nil; command("new_session") }
    public func close(_ completion: @escaping () -> Void) {
        guard let child else { completion(); return }
        shutdownCallback = completion; child.close()
    }
    private func render(_ text: String, final: Bool = false) {
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            receivedText = true; progress = "回复中"; notice = nil; lastIssue = nil
        }
        if let activeRow { lines[activeRow].text = text }
        else if !text.isEmpty { activeRow = lines.count; lines.append(ChatLine("assistant", text)) }
        if let activeRow { liveOutput.send((lines[activeRow].id, text, final)) }
    }
    private func receive(_ event: WireEvent) {
        switch event {
        case let .response(id, ok, error, data):
            guard let name = pending.removeValue(forKey: id) else { return }
            if !ok {
                let reason = error ?? "pi 拒绝了 \(name)。"
                if name == "get_messages" { fail(reason) }
                else { notice = reason; phase = name == "abort" ? .generating : .ready }
                return
            }
            switch name {
            case "get_messages":
                lines = (data["messages"] as? [Object] ?? []).compactMap { message in
                    guard let role = message["role"] as? String, ["user", "assistant"].contains(role) else { return nil }
                    let text = textContent(message); return text.isEmpty ? nil : ChatLine.restored(role, text)
                }; phase = .ready
            case "new_session": if data["cancelled"] as? Bool != true { lines = [] }; phase = .ready
            case "prompt": if data["disposition"] as? String == "handled" { phase = .ready }
            case "abort": if phase == .stopping { phase = .ready; notice = "已停止生成。" }
            default: break
            }
        case .start: blocks = [:]; activeRow = nil // retain the previous failure during backoff until real output arrives
        case let .delta(i, part): blocks[i, default: ""] += part; render(blocks.keys.sorted().compactMap { blocks[$0] }.joined(separator: "\n"))
        case let .blockEnd(i, text): blocks[i] = text; render(blocks.keys.sorted().compactMap { blocks[$0] }.joined(separator: "\n"))
        case let .final(text, reason, error):
            render(text, final: true); activeRow = nil; blocks = [:]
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
            phase = .ready
        case .ignored: break
        }
    }
}
