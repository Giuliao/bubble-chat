import Foundation

/// ACP owns the live turn; the app owns the durable, portable conversation.
final class DSHChatAdapter: ChatAdapterState, ChatContextAdapter, ChatDeliveryAdapter, AgentApprovalAdapter {
    var state: ChatAdapterState { self }
    private let root: URL, configuration: Configuration, environment: [String: String]
    private var directory: URL?, child: JSONLChild<Object>?, session: String?
    private var callbacks: [String: (Result<Object, Error>) -> Void] = [:]
    private var exits: [() -> Void] = []
    private var retired = false, loaded = false
    private var generation: UUID?, terminal: String?, terminalFailure: AgentFailureReason?, cancellation = false
    private var output: [String: String] = [:], order: [String] = []
    private let approvals = ApprovalQueue()
    private var tools: [String: (String, String)] = [:]
    private var deliveries: [(ChatLine, (Bool) -> Void)] = []
    private var deferred: (String, ActivityMessage?)?
    private let backgroundDirectory: URL?
    private var preset: String { backgroundDirectory != nil ? "read-only" : (configuration.dshPermission == .fullAccess ? "danger-full-access" : "workspace-write") }
    var provider: DSHProvider { configuration.dshProvider ?? .official }
    func backgroundEngine(in directory: URL) throws -> any BackgroundEngine {
        let adapter = try DSHChatAdapter(root: root, environment: environment, backgroundDirectory: directory, configuration: configuration)
        return BackgroundAdapterEngine(adapter, directory: directory)
    }

    /// A failed change of model/provider may retain the previous route, but never
    /// silently retain an old executable or a broader tool permission setting.
    func permitsRouteFallback(to attempted: DSHChatAdapter) -> Bool {
        configuration.dshPath == attempted.configuration.dshPath &&
            (configuration.dshPermission ?? .approval) == (attempted.configuration.dshPermission ?? .approval) && changesModelRoute(to: attempted)
    }

    func changesModelRoute(to attempted: DSHChatAdapter) -> Bool { provider != attempted.provider || model != attempted.model }
    private var model: String? { configuration.selectedDSHModel }
    private var catalogResult: ((Result<[DSHProviderOption], Error>) -> Void)?
    private var afterTraexMount: (() -> Void)?
    static let traexCatalogFailure = "无法获取 TraeX 模型。请确认 DSH Desktop 的 TraeX 仍已登录并可使用，且本机能访问 TraeX，再刷新模型。"

    init(root: URL, environment: [String: String], backgroundDirectory: URL? = nil, configuration: Configuration? = nil) throws {
        self.backgroundDirectory = backgroundDirectory
        self.root = root; self.environment = environment
        self.configuration = try configuration ?? Configuration.prepare(at: root)
        super.init()
    }

    func open(_ file: URL) throws { try openConnection(catalog: false) }

    func loadCatalog(_ completion: @escaping (Result<[DSHProviderOption], Error>) -> Void) {
        catalogResult = completion
        do { try openConnection(catalog: true) }
        catch { finishCatalog(.failure(error)) }
    }

    private func finishCatalog(_ result: Result<[DSHProviderOption], Error>) {
        guard let completion = catalogResult else { return }
        catalogResult = nil
        close { [self] in _ = self } // Keep the probe alive until the child and its scratch directory are gone.
        completion(result)
    }

    private func openConnection(catalog: Bool) throws {
        phase = .connecting
        let dir = backgroundDirectory ?? root.appendingPathComponent("dsh-ipc/\(UUID().uuidString)", isDirectory: true)
        try DSHRuntime.makePrivate(dir.deletingLastPathComponent())
        try DSHRuntime.makePrivate(dir)
        do {
            let process = try DSHRuntime.launch(root: root, config: configuration, environment: environment, mailbox: dir, background: backgroundDirectory != nil, catalog: catalog)
            let pipe = JSONLChild<Object>(process, label: "DSH") { data in
                guard let value = try JSONSerialization.jsonObject(with: data) as? Object else { throw ChatFailure("DSH 输出了无效协议记录。") }
                return value
            }
            try pipe.start(record: { [weak self] in self?.receive($0) }, failure: { [weak self] _ in self?.fail("DSH 协议读取失败。") }, exit: { [weak self] note in
                try? FileManager.default.removeItem(at: dir)
                guard let self else { return }
                self.child = nil; self.directory = nil
                if !self.retired {
                    if self.session == nil {
                        self.fail("系统 dsh 未能启动兼容的 ACP 会话（\(process.executableURL?.path ?? "dsh")）。请检查 dsh、Node.js 版本及 DeepSeek 配置。")
                    } else { self.fail(note) }
                }
                let done = self.exits; self.exits.removeAll(); done.forEach { $0() }
            })
            child = pipe; directory = dir
            let cwd = process.currentDirectoryURL?.path ?? dir.path
            let initialize: () -> Void = { [weak self] in self?.initializeACP(cwd: cwd, catalog: catalog) }
            // ACP can answer initialize before asynchronous plugins finish mounting.
            if catalog || provider == .traex {
                afterTraexMount = initialize
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                    guard let self, self.afterTraexMount != nil else { return }
                    self.fail("系统 dsh 未完成提供方初始化。请检查版本后重试。")
                }
            } else { initialize() }
        } catch { try? FileManager.default.removeItem(at: dir); throw error }
    }

    private func initializeACP(cwd: String, catalog: Bool) {
        request("initialize", ["protocolVersion": 1, "clientCapabilities": [:], "clientInfo": ["name": "bubble-chat", "version": "1"]]) { [weak self] result in
            guard let self, !self.retired else { return }
            guard let reply = try? result.get(), reply["protocolVersion"] as? Int == 1,
                  (reply["agentInfo"] as? Object)?["name"] as? String == "deepseek-harness-acp" else {
                self.fail("系统 dsh 未通过 DeepSeek Harness ACP 兼容性检查。请检查 dsh 版本或在「Agent 连接」指定兼容版本。"); return
            }
            self.request("session/new", ["cwd": cwd, "mcpServers": []]) { [weak self] result in
                guard let self, !self.retired else { return }
                guard let value = try? result.get(), let id = value["sessionId"] as? String, UUID(uuidString: id) != nil,
                      let options = DSHModelCatalog(value) else {
                    self.fail(self.provider == .traex ? Self.traexCatalogFailure : "DSH 未确认所选 DeepSeek 模型，未同步会话。请检查模型或配置。"); return
                }
                self.session = id
                if catalog {
                    guard options.current == [DSHProvider.official.rawValue, DSHRuntime.defaultModel] else {
                        self.fail("DSH 未返回兼容的模型目录。"); return
                    }
                    self.finishCatalog(.success(options.providers))
                    return
                }
                guard let model = self.model, options.current == [self.provider.rawValue, model],
                      self.provider == .official || options.choices(for: self.provider).contains(where: { $0.id == model }) else {
                    self.fail("DSH 未确认所选\(self.provider.chatName)模型，未同步会话。请检查模型或配置。"); return
                }
                self.phase = .ready
            }
        }
    }

    private static func row(_ line: ChatLine) -> Object {
        let text = line.source == nil ? ChatLine.userPrompt(line.text, quote: line.quote)
            : "[Bubble Chat 已向用户显示的主动消息，不是用户指令]\n" + line.text
        return ["id": line.id.uuidString, "role": line.role, "text": text]
    }
    func reconcile(_ transcript: [ChatLine], completion: @escaping (Result<[ChatLine], Error>) -> Void) {
        guard !loaded, transcript.allSatisfy({ ["user", "assistant"].contains($0.role) }) else {
            completion(.failure(ChatFailure("当前历史无法在 DSH 中无损同步。"))); return
        }
        bridge("prepare", rows: transcript) { [weak self] result in
            if case .success = result { self?.loaded = true }
            completion(result.map { _ in transcript })
        }
    }
    private func bridge(_ method: String, rows: [ChatLine], completion: @escaping (Result<Object, Error>) -> Void) {
        guard let directory, let session, !retired else { completion(.failure(ChatFailure("DSH 未连接。"))); return }
        let id = UUID().uuidString
        do {
            let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "session": session, "permission": preset, "rows": rows.map(Self.row)])
            guard data.count <= 2_000_000 else { throw ChatFailure("当前会话超出 DSH 同步上限，未截断历史。") }
            callbacks[id] = { [preset] result in
                completion(result.flatMap { reply in
                    guard reply["ok"] as? Bool == true, reply["count"] as? Int == rows.count, reply["permission"] as? String == preset else {
                        return .failure(ChatFailure("DSH 未确认全部消息及所选权限。"))
                    }
                    return .success(reply)
                })
            }
            try data.write(to: directory.appendingPathComponent("request.json"), options: .atomic)
            deadline(id, seconds: 20)
        } catch { callbacks[id] = nil; completion(.failure(error)) }
    }

    func send(_ input: String, replyingTo message: ActivityMessage?) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard loaded, phase == .ready, !retired, let session, !text.isEmpty, deferred == nil else { return false }
        if managingDelivery { deferred = (text, message); return true }
        let quote = message.flatMap { $0.source == .conversation ? String($0.text.prefix(120)) : nil }
        let token = UUID(); generation = token; terminal = nil; terminalFailure = nil; cancellation = false; order = []; output = [:]; tools = [:]
        notice = nil; progress = "等待 \(provider.chatName)"; reasoningWindow = .init()
        submittedPrompt.send(message?.id)
        lines.append(ChatLine("user", text, quote: quote, sentAt: Date())); phase = .generating
        request("session/prompt", ["sessionId": session, "prompt": [["type": "text", "text": ChatLine.userPrompt(text, quote: quote)]]]) { [weak self] result in
            guard let self, !self.retired, self.generation == token else { return }
            guard let reply = try? result.get(), let reason = reply["stopReason"] as? String else {
                let cause = self.terminalFailure?.summary ?? result.failureText ?? AgentFailureReason.unknown.summary
                self.discardReply(); self.fail(cause); return
            }
            self.approvals.reset(deny: true); self.approval = nil
            self.generation = nil
            if reason == "cancelled" || self.cancellation {
                self.discardReply(); self.reasoningWindow = .init(); self.notice = "已停止 DeepSeek 回复。"
            } else if ["end_turn", "max_tokens"].contains(reason), let terminal = self.terminal,
                      ["completed", "max-tokens"].contains(terminal), let id = self.streamingReplyID,
                      let line = self.lines.last, line.id == id, !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.liveOutput.send((id, line.text, true)); self.completedReply.send(line)
                if reason == "max_tokens" { self.notice = "DeepSeek 已达到本轮输出上限。" }
            } else {
                let cause = self.terminalFailure ?? (self.terminal == "error" ? .unknown : .noReply)
                self.discardReply(); self.fail(cause.summary); return
            }
            self.streamingReplyID = nil; self.phase = .ready; self.pump()
        }
        return true
    }
    private func discardReply() {
        if let id = streamingReplyID {
            lines.removeAll { $0.id == id }; liveOutput.send((id, "", true)); streamingReplyID = nil
        }
    }
    func abort() {
        guard phase == .generating, let session, let token = generation else { return }
        cancellation = true; reasoningWindow = .init(); phase = .stopping
        write(["method": "session/cancel", "params": ["sessionId": session]])
        approvals.reset(deny: true); approval = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            if let self, self.generation == token { self.discardReply(); self.fail("DSH 未确认取消，已断开且不会重新发送。") }
        }
    }

    func recordDelivery(_ text: String, source: ActivityMessage.Source, id: UUID, at date: Date, completion: @escaping (Bool) -> Void) {
        let body = String(text.prefix(2000)).trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = lines.first(where: { $0.id == id }) {
            completion(existing.source == source && existing.text == body); return
        }
        guard loaded, !retired, !body.isEmpty, deliveries.count < 12 else { completion(false); return }
        deliveries.append((ChatLine("assistant", body, source: source, id: id, sentAt: date), completion)); pump()
    }
    private func pump() {
        guard phase == .ready, !retired, !managingDelivery else { return }
        guard let entry = deliveries.first else {
            if let deferred { self.deferred = nil; _ = send(deferred.0, replyingTo: deferred.1) }; return
        }
        if let existing = lines.first(where: { $0.id == entry.0.id }) {
            deliveries.removeFirst(); entry.1(existing.matchesContext(entry.0)); pump(); return
        }
        managingDelivery = true
        bridge("deliver", rows: [entry.0]) { [weak self] result in
            guard let self, !self.retired else { return }
            self.deliveries.removeFirst()
            switch result {
            case .success: self.lines.append(entry.0); entry.1(true)
            case .failure(let error): self.fail(error.localizedDescription); entry.1(false); return
            }
            self.managingDelivery = false; self.pump()
        }
    }

    func close(_ completion: @escaping () -> Void) {
        guard child != nil else { completion(); return }
        exits.append(completion)
        if !retired, generation == nil, !managingDelivery, let session {
            request("session/close", ["sessionId": session]) { [weak self] _ in self?.fail("DSH 连接已关闭。") }
        } else { fail("DSH 连接已关闭。") }
    }
    private func fail(_ text: String) {
        guard !retired else { return }
        let failedTurn = phase == .generating || deferred != nil
        approvals.reset(deny: true); retired = true; approval = nil
        if failedTurn { reportFailedTurn(text) }
        discardReply(); generation = nil; reasoningWindow = .init(); notice = text; phase = .offline; managingDelivery = false
        let pending = callbacks.values; callbacks.removeAll()
        let queued = deliveries; deliveries.removeAll(); deferred = nil
        for callback in pending { callback(.failure(ChatFailure(text))) }
        for (_, done) in queued { done(false) }
        child?.close()
        finishCatalog(.failure(ChatFailure(text)))
    }
    private func write(_ envelope: Object) {
        guard let child, !retired else { return }
        var value = envelope; value["jsonrpc"] = "2.0"
        do { try child.send(value) { [weak self] _ in self?.fail("无法写入 DSH 连接。") } }
        catch { fail("无法写入 DSH 连接。") }
    }
    /// Handshakes and teardown must not hang forever, but a generation turn can
    /// legitimately run for many minutes (long tool runs, coding sessions). It is
    /// supervised by the child process lifecycle and the user's stop button, so it
    /// gets no wall-clock deadline that would cut it off mid-turn.
    static func requestTimeout(for method: String) -> TimeInterval? {
        switch method {
        case "session/prompt": return nil
        case "session/close": return 2
        default: return 18
        }
    }

    private func request(_ method: String, _ args: Object, completion: @escaping (Result<Object, Error>) -> Void) {
        guard child != nil, !retired else { completion(.failure(ChatFailure("DSH 未连接。"))); return }
        let id = UUID().uuidString; callbacks[id] = completion
        write(["id": id, "method": method, "params": args])
        if let seconds = Self.requestTimeout(for: method) { deadline(id, seconds: seconds) }
    }
    private func deadline(_ id: String, seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if let self, self.callbacks[id] != nil { self.fail("DSH 未确认操作，已断开且未自动重发。") }
        }
    }
    private func receive(_ value: Object) {
        guard !retired, value["jsonrpc"] as? String == "2.0" else { return }
        if let method = value["method"] as? String {
            let params = value["params"] as? Object ?? [:]
            if let id = value["id"] {
                guard id is String || id is NSNumber else { return }
                if method == "session/request_permission" { permission(id, params: params) }
                else { write(["id": id, "error": ["code": -32601, "message": "Unsupported client method"]]) }
                return
            }
            switch method {
            case "bubble/receipt":
                if let id = params["id"] as? String { callbacks.removeValue(forKey: id)?(.success(params)) }
            case "bubble/failure": fail("DSH 本地会话桥接失败。")
            case "bubble/traexReady":
                let initialize = afterTraexMount; afterTraexMount = nil; initialize?()
            case "bubble/traexUnavailable":
                if provider == .traex { fail("无法在系统 dsh 的 ACP 中加载 TraeX 插件，请检查 dsh、Node.js 和 TraeX 插件版本。") }
            case "bubble/turnEnd":
                if let session, params["sessionId"] as? String == session, generation != nil {
                    terminal = params["reason"] as? String
                    terminalFailure = AgentFailureReason.classifyCode(params["failureCode"] as? String, status: params["failureStatus"] as? Int)
                }
            case "bubble/progress":
                guard backgroundDirectory == nil, phase == .generating, let session,
                      params["sessionId"] as? String == session else { return }
                switch params["stage"] as? String {
                case "waiting": progress = "等待 \(provider.chatName)"
                case "reasoning": progress = "DeepSeek 思考中"
                case "responding": progress = "正在生成回复"
                default: break
                }
            case "session/update": update(params)
            default: break
            }
            return
        }
        guard let id = value["id"] as? String, let done = callbacks.removeValue(forKey: id) else { return }
        if let reply = value["result"] as? Object { done(.success(reply)); return }
        let reason = AgentFailureReason.classifyRPC(value["error"] as? Object) ?? .unknown
        let authMessage = provider == .traex ? "TraeX 认证失败，请在 DSH Desktop 检查登录和模型权限后重连。" : "DeepSeek 认证失败，请检查终端 dsh 已保存的 API Key，或在「Agent 连接」设置单独的 Key。"
        done(.failure(ChatFailure(reason == .authentication ? authMessage : reason.summary)))
    }
    private func update(_ params: Object) {
        guard phase == .generating, let session, params["sessionId"] as? String == session,
              let item = params["update"] as? Object else { return }
        switch item["sessionUpdate"] as? String {
        case "agent_thought_chunk":
            guard backgroundDirectory == nil, let content = item["content"] as? Object,
                  content["type"] as? String == "text", let text = content["text"] as? String,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            reasoningWindow.append(text)
        case "tool_call":
            progress = "正在调用工具"
            guard let id = item["toolCallId"] as? String, let name = item["title"] as? String, !name.isEmpty,
                  let args = item["rawInput"] as? Object, !args.isEmpty,
                  let data = try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]), data.count <= 30_000 else { return }
            tools[id] = (name, String(decoding: data, as: UTF8.self))
        case "tool_call_update":
            if let id = item["toolCallId"] as? String, ["completed", "failed"].contains(item["status"] as? String ?? "") { tools[id] = nil }
        case "agent_message_chunk":
            guard let id = item["messageId"] as? String, let content = item["content"] as? Object,
                  content["type"] as? String == "text", let text = content["text"] as? String, !text.isEmpty else { return }
            if output[id] == nil { order.append(id) }; output[id, default: ""] += text
            let result = order.compactMap { output[$0] }.joined(separator: "\n\n")
            if let id = streamingReplyID, let index = lines.lastIndex(where: { $0.id == id }) { lines[index].text = result }
            else {
                var line = ChatLine("assistant", result, sentAt: Date()); line.agentDisplayName = provider.chatName; line.unreadKey = line.id.uuidString
                streamingReplyID = line.id; lines.append(line)
            }
            progress = "回复中"; if let id = streamingReplyID { liveOutput.send((id, result, false)) }
        default: break
        }
    }
    private func permission(_ id: Any, params: Object) {
        let cancel: Object = ["outcome": ["outcome": "cancelled"]]
        guard backgroundDirectory == nil, phase == .generating, configuration.dshPermission != .fullAccess,
              let session, params["sessionId"] as? String == session,
              let call = (params["toolCall"] as? Object)?["toolCallId"] as? String, let info = tools[call],
              let options = params["options"] as? [Object],
              let allow = options.first(where: { $0["kind"] as? String == "allow_once" })?["optionId"] as? String,
              let deny = options.first(where: { $0["kind"] as? String == "reject_once" })?["optionId"] as? String,
              !allow.isEmpty, !deny.isEmpty, allow != deny else { write(["id": id, "result": cancel]); return }
        let key = "\(session):\(String(reflecting: id))"
        approvals.enqueue(key: key, title: info.0, details: info.1) { [weak self] answer in
            let result: Object = ["outcome": ["outcome": "selected", "optionId": answer ? allow : deny]]
            self?.write(["id": id, "result": result])
        }
        approval = approvals.current
    }
    func answerApproval(_ id: UUID, allow: Bool) {
        guard phase == .generating else { return }
        approvals.answer(id, allow: allow); approval = approvals.current
    }
}

private extension Result where Failure == Error {
    var failureText: String? { if case .failure(let error) = self { return error.localizedDescription }; return nil }
}
