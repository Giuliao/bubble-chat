import Foundation
import Combine

public protocol BackgroundEngine: AnyObject {
    func request(prompt: String, trace: @escaping (String) -> Void, notifyOnCancel: Bool, completion: @escaping (String?) -> Void) -> Bool
    func cancel()
}

/// One independent request per feature. The committed chat selection is the routing authority.
public final class BackgroundAgent {
    private weak var chat: ChatSession?
    private let make: () throws -> any BackgroundEngine
    public enum Output { case shortLine, structured }
    private let timeout: TimeInterval, output: Output
    private var engine: (any BackgroundEngine)?, token: UUID?, timer: DispatchWorkItem?, observation: AnyCancellable?
    private var onCancel: (() -> Void)?
    private var routeObservation: AnyCancellable?
    public var isBusy: Bool { token != nil }
    public var agentName: String { chat?.agentName ?? "Agent" }

    init(chat: ChatSession, timeout: TimeInterval, output: Output, make: @escaping () throws -> any BackgroundEngine) {
        self.chat = chat; self.timeout = timeout; self.output = output; self.make = make
        observation = chat.$agentID.removeDuplicates().dropFirst().sink { [weak self] _ in self?.cancel() }
        routeObservation = chat.committedRouteChanged.sink { [weak self] in self?.cancel() }
    }

    public func cancel() {
        token = nil; timer?.cancel(); timer = nil
        let old = engine; engine = nil; old?.cancel()
        let callback = onCancel; onCancel = nil; callback?()
    }

    @discardableResult public func request(prompt: String, trace: @escaping (String) -> Void = { _ in }, notifyOnCancel: Bool = false,
                                           completion: @escaping (String?) -> Void) -> Bool {
        guard !isBusy else { trace("busy"); return false }
        guard let chat, chat.phase != .connecting, chat.canUseConnectedRoute else { trace("backend_not_ready"); return false }
        let id = UUID(); token = id
        let finish: (String?) -> Void = { [weak self] text in
            guard let self, self.token == id else { return }
            self.onCancel = nil; self.cancel()
            let cleaned = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !cleaned.isEmpty else { completion(nil); return }
            switch self.output {
            case .shortLine: completion(String(cleaned.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(180)))
            case .structured: completion(cleaned.utf8.count <= 16_384 ? cleaned : nil)
            }
        }
        onCancel = notifyOnCancel ? { completion(nil) } : nil
        // A cold CLI start can take most of the timeout on its own (18s observed for DSH), so the
        // reply clock only starts once the engine reports the prompt was queued. Startup still
        // gets its own watchdog so a hung process cannot hold the request forever.
        let arm: (TimeInterval) -> Void = { [weak self] seconds in
            guard let self, self.token == id else { return }
            self.timer?.cancel()
            let timer = DispatchWorkItem { [weak self] in if self?.token == id { trace("timeout"); finish(nil) } }
            self.timer = timer
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: timer)
        }
        let replyTimeout = timeout
        arm(max(replyTimeout, 30))
        let traced: (String) -> Void = { status in
            trace(status)
            if status == "prompt_queued" { DispatchQueue.main.async { arm(replyTimeout) } }
        }
        do {
            let engine = try make(); self.engine = engine
            if !engine.request(prompt: prompt, trace: traced, notifyOnCancel: false, completion: finish) { finish(nil) }
        } catch { trace("background_unavailable"); finish(nil) }
        return true
    }
}

/// Reuses only the wire adapter, not the state or transcript of ChatSession.
final class BackgroundAdapterEngine: BackgroundEngine {
    private let adapter: any ChatContextAdapter
    private let directory: URL
    private var listener: AnyCancellable?, done: ((String?) -> Void)?
    private var started = false, sent = false, closing = false
    init(_ adapter: any ChatContextAdapter, directory: URL) { self.adapter = adapter; self.directory = directory }

    func request(prompt: String, trace: @escaping (String) -> Void, notifyOnCancel: Bool, completion: @escaping (String?) -> Void) -> Bool {
        guard !started, !closing else { return false }
        started = true; done = completion
        listener = adapter.state.$phase.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] phase in
            guard let self, self.done != nil else { return }
            if phase == .offline { self.finish(nil, trace: trace); return }
            guard phase == .ready else { return }
            if self.sent {
                let line = self.adapter.state.lines.last
                self.finish(self.adapter.state.notice == nil && line?.role == "assistant" ? line?.text : nil, trace: trace)
            } else {
                self.sent = true
                self.adapter.reconcile([]) { [weak self] result in
                    guard let self, self.done != nil else { return }
                    let task = "仅根据下方任务和已提供的材料直接输出文字，不调用工具。\n\n" + prompt
                    guard case .success = result, self.adapter.send(task, replyingTo: nil) else { self.finish(nil, trace: trace); return }
                    trace("prompt_queued")
                }
            }
        }
        do { try adapter.open(directory.appendingPathComponent("isolated")); trace("child_started") }
        catch { finish(nil, trace: trace) }
        return true
    }

    private func finish(_ text: String?, trace: (String) -> Void) {
        guard let callback = done else { return }
        done = nil
        trace(text == nil ? "background_failed" : "reply_received")
        callback(text)
    }

    func cancel() {
        guard !closing else { return }; closing = true
        done = nil; listener?.cancel(); listener = nil
        let directory = directory
        adapter.close { [adapter] in
            _ = adapter
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
