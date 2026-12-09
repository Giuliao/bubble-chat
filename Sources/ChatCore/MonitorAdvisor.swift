import Foundation

/// Main-queue owned. Each alert has a separate, ephemeral RPC process; no tool or extension execution.
public final class MonitorAdvisor {
    private let root: URL, environment: [String: String], timeout: TimeInterval
    private var child: PiChild?, token: UUID?
    public init(root: URL, environment: [String: String] = ProcessInfo.processInfo.environment, timeout: TimeInterval = 20) {
        self.root = root; self.environment = environment; self.timeout = timeout
    }
    public func cancel() { token = nil; child?.close(); child = nil }
    /// Returns false if another event already has a pending request.
    @discardableResult public func request(_ alert: MonitorAlert, completion: @escaping (String?) -> Void) -> Bool {
        request(prompt: alert.prompt, completion: completion)
    }
    @discardableResult public func request(prompt: String, completion: @escaping (String?) -> Void) -> Bool {
        guard token == nil else { return false }
        let id = UUID(); token = id
        var final: String?
        func finish(_ result: String?) {
            guard self.token == id else { return }; self.cancel(); completion(result)
        }
        do {
            let config = try Configuration.prepare(at: root)
            var env = environment; env["PI_OFFLINE"] = "1" // avoid catalog refresh; selected model still connects normally
            let peer = try PiChild(config.launch(root: root, environment: env, isolatedAdvice: true))
            try peer.start(record: { [weak self] event in
                guard self?.token == id else { return }
                switch event {
                case let .response(reply, ok, _, data) where reply == id.uuidString:
                    if !ok || data["disposition"] as? String == "handled" { finish(nil) }
                case let .final(text, reason, _):
                    let cleaned = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    final = reason == "stop" && !cleaned.isEmpty ? String(cleaned.prefix(180)) : nil
                case let .settled(aborted): finish(aborted ? nil : final)
                default: break
                }
            }, failure: { _ in finish(nil) }, exit: { _ in finish(nil) })
            child = peer
            try peer.send(["id": id.uuidString, "type": "prompt", "message": prompt]) { _ in finish(nil) }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        } catch { finish(nil) }
        return true
    }
}
