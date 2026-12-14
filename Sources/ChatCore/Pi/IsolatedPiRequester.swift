import Foundation

/// Main-queue owned. Each alert has a separate, ephemeral RPC process; no tool or extension execution.
public final class IsolatedPiRequester: BackgroundEngine {
    public enum Output { case shortLine, structured }
    private let root: URL, environment: [String: String], timeout: TimeInterval
    private let output: Output
    public var isBusy: Bool { token != nil }
    private var child: PiChild?, token: UUID?
    public init(root: URL, environment: [String: String] = ProcessInfo.processInfo.environment, timeout: TimeInterval = 20, output: Output = .shortLine) {
        self.root = root; self.environment = environment; self.timeout = timeout; self.output = output
    }
    private var onCancel: (() -> Void)?
    public func cancel() {
        token = nil; child?.close(); child = nil
        let callback = onCancel; onCancel = nil; callback?()
    }
    /// Returns false if another event already has a pending request.
    @discardableResult public func request(prompt: String, trace: @escaping (String) -> Void = { _ in }, notifyOnCancel: Bool = false, completion: @escaping (String?) -> Void) -> Bool {
        guard token == nil else { trace("busy"); return false }
        let id = UUID(); token = id
        if notifyOnCancel { onCancel = { completion(nil) } }
        var final: String?, finalStatus = "missing_final"
        func finish(_ status: String, _ result: String? = nil) {
            guard self.token == id else { return }
            self.onCancel = nil
            trace(status); self.cancel(); completion(result)
        }
        var failureStatus = "configuration_failed"
        do {
            let config = try Configuration.prepare(at: root)
            var env = environment; env["PI_OFFLINE"] = "1" // avoid catalog refresh; selected model still connects normally
            failureStatus = "launch_failed"
            let peer = try PiChild(config.launch(root: root, environment: env, isolatedAdvice: true))
            try peer.start(record: { [weak self] event in
                guard self?.token == id else { return }
                switch event {
                case let .response(reply, ok, _, data) where reply == id.uuidString:
                    if !ok { finish("rpc_rejected") }
                    else if data["disposition"] as? String == "handled" { finish("rpc_handled_without_reply") }
                    else { trace("rpc_accepted") }
                case .retry: trace("provider_retry")
                case let .final(text, reason, error, _):
                    if reason == "stop" {
                        switch self?.output {
                        case .structured:
                            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            final = !value.isEmpty && value.utf8.count <= 16_384 ? value : nil
                        default:
                            let cleaned = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                            final = cleaned.isEmpty ? nil : String(cleaned.prefix(180))
                        }
                        finalStatus = final == nil ? "empty_reply" : "reply_received"
                    } else {
                        final = nil
                        finalStatus = Self.modelStatus(reason: reason, error: error)
                    }
                case let .settled(aborted):
                    if aborted && finalStatus == "missing_final" { finish("aborted") }
                    else if aborted && final != nil { finish("aborted") }
                    else { finish(finalStatus, final) }
                default: break
                }
            }, failure: { _ in finish("protocol_error") }, exit: { _ in finish("child_exited") })
            child = peer
            trace("child_started")
            failureStatus = "prompt_write_failed"
            try peer.send(["id": id.uuidString, "type": "prompt", "message": prompt]) { _ in finish("prompt_write_failed") }
            trace("prompt_queued")
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish("timeout") }
        } catch { finish(failureStatus) }
        return true
    }
    static func modelStatus(reason: String?, error: String?) -> String {
        let detail = (error ?? "").lowercased()
        for code in [401, 403, 429, 503] {
            if detail.range(of: "\\b\(code)\\b", options: .regularExpression) != nil { return "provider_http_\(code)" }
        }
        if detail.contains("api key") || detail.contains("unauthorized") { return "provider_auth" }
        if detail.contains("timed out") || detail.contains("timeout") { return "provider_timeout" }
        if detail.contains("network") || detail.contains("connection") || detail.contains("fetch failed") { return "provider_network" }
        if reason == "aborted" { return "aborted" }
        if reason == "length" { return "output_limit" }
        return "model_failed"
    }
}
