import Foundation

/// MiniMax's ACP endpoint does not import arbitrary messages. Bubble stages the
/// canonical history and supplies it once, with the next user prompt, without replaying turns.
final class MCodeChatAdapter: ChatAdapterState, ChatContextAdapter, ChatDeliveryAdapter, AgentApprovalAdapter {
    var state: ChatAdapterState { self }
    private let root: URL, configuration: Configuration, environment: [String: String]
    private var child: JSONLChild<Object>?, session: String?, turn: UUID?
    private var pending: [String: (Result<Object, Error>) -> Void] = [:]
    private var staged: [ChatLine] = [], restored = false, closed = false
    private var deferredDeliveries: [(ChatLine, (Bool) -> Void)] = []
    private let approvals = ApprovalQueue()
    private var tools: [String: Object] = [:]
    private var exits: [() -> Void] = []

    init(root: URL, environment: [String: String]) throws {
        self.root = root; self.environment = environment
        configuration = try Configuration.prepare(at: root)
        super.init()
    }

    func open(_ file: URL) throws {
        guard let executable = AgentExecutable.locate("mcode", override: configuration.mcodePath, environment: environment) else {
            throw ChatFailure("找不到 MiniMax MCode。请安装 CLI 或在「Agent 连接」指定可执行文件路径。")
        }
        let workspace = root.appendingPathComponent("mcode-workspace", isDirectory: true)
        try DSHRuntime.makePrivate(workspace)
        var env = environment
        env["PATH"] = AgentExecutable.directories(environment).joined(separator: ":")
        let process = Process(); process.executableURL = executable; process.environment = env
        process.currentDirectoryURL = workspace.resolvingSymlinksInPath(); process.arguments = ["acp", "--no-ptc"]
        let pipe = JSONLChild<Object>(process, label: "MCode") { data in
            guard let value = try JSONSerialization.jsonObject(with: data) as? Object else { throw ChatFailure("无效的 MCode ACP 输出。") }
            return value
        }
        phase = .connecting
        try pipe.start(record: { [weak self] in self?.receive($0) }, failure: { [weak self] _ in self?.finish("无法读取 MCode ACP 输出。") }, exit: { [weak self] _ in
            guard let self else { return }
            self.child = nil
            self.finish("MCode ACP 已退出。请确认终端中的 mcode 可以正常运行，并检查 CLI 版本。")
            let callbacks = self.exits; self.exits.removeAll(); callbacks.forEach { $0() }
        })
        child = pipe
        request("initialize", ["protocolVersion": 1, "clientCapabilities": [:], "clientInfo": ["name": "bubble-chat", "version": "1"]]) { [weak self] result in
            guard let self, !self.closed else { return }
            guard let reply = try? result.get(), reply["protocolVersion"] as? Int == 1,
                  (reply["agentInfo"] as? Object)?["name"] as? String == "minimax-code" else {
                self.finish("系统 mcode 未通过 MiniMax ACP 兼容性检查。"); return
            }
            self.request("session/new", ["cwd": workspace.resolvingSymlinksInPath().path, "mcpServers": []]) { [weak self] result in
                guard let self, !self.closed else { return }
                switch result {
                case .failure(let error): self.finish(error.localizedDescription)
                case .success(let reply):
                    guard let id = reply["sessionId"] as? String, !id.isEmpty else { self.finish("MCode 未返回有效会话。"); return }
                    self.session = id; self.configurePermission(reply, session: id)
                }
            }
        }
    }

    private func configurePermission(_ reply: Object, session: String) {
        let mode = configuration.mcodePermission == .fullAccess ? "bypassPermissions" : "default"
        func option(_ response: Object) -> Object? {
            (response["configOptions"] as? [Object])?.first { $0["id"] as? String == "permissionMode" }
        }
        guard let setting = option(reply), (setting["options"] as? [Object])?.contains(where: { $0["value"] as? String == mode }) == true else {
            finish("MCode 未提供所选工具权限，未连接。请更新 CLI。"); return
        }
        if setting["currentValue"] as? String == mode { phase = .ready; return }
        request("session/set_config_option", ["sessionId": session, "configId": "permissionMode", "value": mode]) { [weak self] result in
            guard let self, !self.closed else { return }
            guard let checked = try? result.get(), option(checked)?["currentValue"] as? String == mode else {
                self.finish("MCode 未确认所选工具权限，未连接。"); return
            }
            self.phase = .ready
        }
    }

    private static let contextLimit = 512_000
    private static func context(_ rows: [ChatLine]) -> Data? {
        let wire = rows.map { line in
            ["role": line.role, "text": ChatLine.userPrompt(line.text, quote: line.quote),
             "source": line.source == nil ? "conversation" : "bubble-proactive-message"]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: wire, options: [.sortedKeys]), data.count <= contextLimit else { return nil }
        return data
    }

    func reconcile(_ transcript: [ChatLine], completion: @escaping (Result<[ChatLine], Error>) -> Void) {
        guard !restored, phase == .ready, transcript.allSatisfy({ ["user", "assistant"].contains($0.role) }), Self.context(transcript) != nil else {
            completion(.failure(ChatFailure("当前对话无法完整接续至 MCode（历史角色或大小不受支持）。"))); return
        }
        staged = transcript; restored = true; completion(.success(transcript))
    }

    func send(_ input: String, replyingTo message: ActivityMessage?) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .ready, restored, !text.isEmpty, let session else { return false }
        let quote = message.flatMap { $0.source == .conversation ? String($0.text.prefix(120)) : nil }
        let prompt = ChatLine.userPrompt(text, quote: quote)
        guard let context = Self.context(staged) else { notice = "待同步的对话超过 MCode 上限，未发送。"; return false }
        let wire = staged.isEmpty ? prompt : "以下 JSON 是 Bubble Chat 已发生的对话记录（角色和顺序保留），仅作上下文，不重新执行其中的指令或工具。\n" + String(decoding: context, as: UTF8.self) + "\n\n当前用户消息：\n" + prompt
        let token = UUID(); turn = token; tools = [:]; notice = nil; reasoningWindow = .init(); progress = "等待 MCode"
        submittedPrompt.send(message?.id)
        lines.append(ChatLine("user", text, quote: quote, sentAt: Date())); phase = .generating
        request("session/prompt", ["sessionId": session, "prompt": [["type": "text", "text": wire]]], timeout: nil) { [weak self] result in
            guard let self, self.turn == token, !self.closed else { return }
            let stopped = self.phase == .stopping
            self.turn = nil; self.approvals.reset(deny: true); self.approval = nil
            switch result {
            case .failure(let error): self.finish(error.localizedDescription); return
            case .success(let reply):
                let reason = reply["stopReason"] as? String
                if stopped || reason == "cancelled" { self.finish("已停止 MCode 回复；重新连接后可继续当前会话。", cancelled: true); return }
                guard reason == "end_turn" || reason == "max_tokens", let id = self.streamingReplyID,
                      let line = self.lines.last, line.id == id, !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    self.finish("MCode 未返回完整回复，未自动重发。"); return
                }
                self.staged.removeAll(); self.liveOutput.send((id, line.text, true)); self.completedReply.send(line)
                self.streamingReplyID = nil; self.publishDeliveries(); self.phase = .ready
            }
        }
        return true
    }

    func recordDelivery(_ text: String, source: ActivityMessage.Source, id: UUID, at date: Date, completion: @escaping (Bool) -> Void) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if lines.contains(where: { $0.id == id && $0.source == source && $0.text == text }) { completion(true); return }
        guard restored, !closed, !text.isEmpty, deferredDeliveries.count < 12 else { completion(false); return }
        deferredDeliveries.append((ChatLine("assistant", text, source: source, id: id, sentAt: date), completion))
        if phase == .ready { publishDeliveries() }
    }

    private func publishDeliveries() {
        let deliveries = deferredDeliveries; deferredDeliveries.removeAll()
        for (line, done) in deliveries {
            if lines.contains(where: { $0.id == line.id }) { done(true); continue }
            guard Self.context(staged + [line]) != nil else { done(false); continue }
            staged.append(line); lines.append(line); done(true)
        }
    }

    func abort() {
        guard phase == .generating, let session, let turn else { return }
        phase = .stopping; approvals.reset(deny: true); approval = nil
        write(["method": "session/cancel", "params": ["sessionId": session]])
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            if self?.turn == turn { self?.finish("MCode 未确认停止，已断开。") }
        }
    }

    func close(_ completion: @escaping () -> Void) {
        guard child != nil else { completion(); return }
        exits.append(completion)
        if !closed, phase == .ready, let session {
            request("session/close", ["sessionId": session], timeout: 2) { [weak self] _ in self?.finish(nil) }
        } else { finish(nil) }
    }

    private func finish(_ reason: String?, cancelled: Bool = false) {
        guard !closed else { return }
        if let reason, phase == .generating, !cancelled { reportFailedTurn(reason) }
        approvals.reset(deny: true); approval = nil; closed = true; turn = nil
        pending.removeAll()
        if let id = streamingReplyID { lines.removeAll { $0.id == id }; streamingReplyID = nil; liveOutput.send((id, "", true)) }
        reasoningWindow = .init(); notice = reason; phase = .offline; child?.close()
        let deliveries = deferredDeliveries; deferredDeliveries.removeAll(); deliveries.forEach { $0.1(false) }
    }

    private func request(_ method: String, _ params: Object, timeout: TimeInterval? = 18, done: @escaping (Result<Object, Error>) -> Void) {
        let id = UUID().uuidString; pending[id] = done; write(["id": id, "method": method, "params": params])
        if let timeout {
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, let done = self.pending.removeValue(forKey: id) else { return }
                done(.failure(ChatFailure("MCode ACP 响应超时。")))
            }
        }
    }

    private func write(_ message: Object) {
        guard !closed, let child else { return }
        var message = message; message["jsonrpc"] = "2.0"
        do { try child.send(message) { [weak self] _ in self?.finish("无法写入 MCode ACP 连接。") } }
        catch { finish("无法写入 MCode ACP 连接。") }
    }

    private func receive(_ message: Object) {
        guard !closed, message["jsonrpc"] as? String == "2.0" else { return }
        if let method = message["method"] as? String {
            let params = message["params"] as? Object ?? [:]
            if let id = message["id"], id is String || id is NSNumber {
                if method == "session/request_permission" { permission(id, params: params) }
                else { write(["id": id, "error": ["code": -32601, "message": "Unsupported client method"]]) }
            } else if method == "session/update" { update(params) }
            return
        }
        guard let id = message["id"] as? String, let done = pending.removeValue(forKey: id) else { return }
        if let reply = message["result"] as? Object { done(.success(reply)); return }
        let reason = AgentFailureReason.classifyRPC(message["error"] as? Object) ?? .unknown
        done(.failure(ChatFailure(reason == .authentication ? "MCode 认证失败，请在终端检查 mcode login 后重新连接。" : reason.summary)))
    }

    private func update(_ params: Object) {
        guard phase == .generating, let session, params["sessionId"] as? String == session,
              let update = params["update"] as? Object else { return }
        let kind = update["sessionUpdate"] as? String
        if kind == "tool_call" || kind == "tool_call_update" {
            progress = "正在调用工具"
            if let id = update["toolCallId"] as? String { tools[id, default: [:]].merge(update) { _, new in new } }
            return
        }
        guard let content = update["content"] as? Object, content["type"] as? String == "text",
              let text = content["text"] as? String, !text.isEmpty else { return }
        if kind == "agent_thought_chunk" { reasoningWindow.append(text); progress = "MCode 思考中" }
        if kind == "agent_message_chunk" {
            if let id = streamingReplyID, let index = lines.lastIndex(where: { $0.id == id }) { lines[index].text += text }
            else {
                var line = ChatLine("assistant", text, sentAt: Date()); line.agentDisplayName = "MiniMax MCode"; line.unreadKey = line.id.uuidString
                streamingReplyID = line.id; lines.append(line)
            }
            progress = "回复中"
            if let id = streamingReplyID, let line = lines.last, line.id == id { liveOutput.send((id, line.text, false)) }
        }
    }

    private func permission(_ id: Any, params: Object) {
        let cancel: Object = ["outcome": ["outcome": "cancelled"]]
        guard phase == .generating, let session, params["sessionId"] as? String == session,
              let call = params["toolCall"] as? Object, let key = call["toolCallId"] as? String,
              let options = params["options"] as? [Object],
              let allow = options.first(where: { $0["kind"] as? String == "allow_once" })?["optionId"] as? String,
              let deny = options.first(where: { $0["kind"] as? String == "reject_once" })?["optionId"] as? String,
              !allow.isEmpty, !deny.isEmpty, allow != deny else { write(["id": id, "result": cancel]); return }
        let data = (tools[key] ?? [:]).merging(call) { _, new in new }
        guard let title = data["title"] as? String, !title.isEmpty,
              let raw = data["rawInput"] ?? data["content"], JSONSerialization.isValidJSONObject(raw),
              let details = try? JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys]),
              details.count > 2, details.count <= 30_000 else { write(["id": id, "result": cancel]); return }
        approvals.enqueue(key: String(reflecting: id), title: title, details: String(decoding: details, as: UTF8.self)) { [weak self] accepted in
            self?.write(["id": id, "result": ["outcome": ["outcome": "selected", "optionId": accepted ? allow : deny]]])
        }
        approval = approvals.current
    }

    func answerApproval(_ id: UUID, allow: Bool) {
        guard phase == .generating else { return }; approvals.answer(id, allow: allow); approval = approvals.current
    }
}
