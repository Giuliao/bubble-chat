import Foundation

/// Uses a fresh, ephemeral thread on each connection. The canonical transcript is always
/// the recovery source, so an uncertain import is never retried against the same thread.
final class CodexChatAdapter: ChatAdapterState, ChatContextAdapter, ChatDeliveryAdapter {
    var state: ChatAdapterState { self }
    private let process: Process
    private let model: String?
    private var child: JSONLChild<Object>?
    private var thread: String?, turn: String?
    private var pending: [String: (Result<Object, Error>) -> Void] = [:]
    private var exitCallbacks: [() -> Void] = []
    private var retiring = false, stopping = false, loadedContext = false
    private var promptGeneration = UUID()
    private var itemOrder: [String] = [], items: [String: String] = [:], completedItems = Set<String>()
    private var deliveries: [(ChatLine, (Bool) -> Void)] = []
    private var deferred: (String, ActivityMessage?)?

    private static let disabled = ["shell_tool", "unified_exec", "apps", "plugins", "hooks", "multi_agent",
        "multi_agent_v2", "browser_use", "browser_use_external", "computer_use", "view_image", "image_generation",
        "memories", "goals", "remote_plugin", "tool_suggest", "code_mode", "sleep_tool", "remote_control", "skill_mcp_dependency_install", "shell_snapshot"]

    init(root: URL, environment: [String: String]) throws {
        let config = try Configuration.prepare(at: root)
        model = config.codexModel
        let home = environment["HOME"] ?? FileManager.default.homeDirectoryForCurrentUser.path
        let dirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") } +
            [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        let paths = config.codexPath.map { [($0 as NSString).expandingTildeInPath] } ?? dirs.map { $0 + "/codex" }
        guard let path = paths.first(where: { path in
            var directory: ObjCBool = false
            return path.hasPrefix("/") && FileManager.default.fileExists(atPath: path, isDirectory: &directory) &&
                !directory.boolValue && FileManager.default.isExecutableFile(atPath: path)
        }) else { throw ChatFailure("找不到 Codex CLI，请在 Agent 连接中填写可执行文件的绝对路径。") }
        let work = root.appendingPathComponent("codex-workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        process = Process(); process.executableURL = URL(fileURLWithPath: path); process.currentDirectoryURL = work
        var env = environment; env["PATH"] = dirs.joined(separator: ":")
        if let home = config.codexHome {
            let path = (home as NSString).expandingTildeInPath
            var directory: ObjCBool = false
            guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue else {
                throw ChatFailure("Codex 配置目录不存在或不是绝对路径。")
            }
            env["CODEX_HOME"] = path
        }
        process.environment = env
        let overrides = ["web_search=\"disabled\"", "notify=[]", "allow_login_shell=false", "project_doc_max_bytes=0",
                         "sandbox_mode=\"read-only\"", "approval_policy=\"never\"", "include_environment_context=false"]
        process.arguments = ["app-server", "--listen", "stdio://"] + Self.disabled.flatMap { ["--disable", $0] } + overrides.flatMap { ["-c", $0] }
        super.init()
    }

    func open(_ file: URL) throws {
        phase = .connecting
        let pipe = JSONLChild<Object>(process, label: "Codex") { data in
            guard let message = try? JSONSerialization.jsonObject(with: data) as? Object else { throw ChatFailure("Codex 输出了无效的 JSONL 记录。") }
            return message
        }
        try pipe.start(record: { [weak self] in self?.receive($0) }, failure: { [weak self] in self?.fail($0) }, exit: { [weak self] note in
            guard let self else { return }
            self.child = nil
            if !self.retiring { self.fail(note) }
            let callbacks = self.exitCallbacks; self.exitCallbacks.removeAll(); callbacks.forEach { $0() }
        })
        child = pipe
        request("initialize", ["clientInfo": ["name": "buble_chat", "title": "Buble Chat", "version": "1"]]) { [weak self] result in
            guard let self, self.accept(result) != nil else { return }
            self.write(["method": "initialized"])
            self.checkPolicy()
        }
    }

    private var cwd: String { process.currentDirectoryURL!.path }
    private func checkPolicy() {
        request("config/read", ["cwd": cwd]) { [weak self] result in
            guard let self, let reply = self.accept(result) else { return }
            guard let config = reply["config"] as? Object, let features = config["features"] as? Object,
                  Self.disabled.allSatisfy({ features[$0] as? Bool == false }),
                  let servers = config["mcp_servers"] as? Object,
                  servers.values.allSatisfy({ ($0 as? Object)?["enabled"] as? Bool == false }),
                  config["web_search"] as? String == "disabled", config["allow_login_shell"] as? Bool == false,
                  (config["notify"] as? [String])?.isEmpty == true else {
                self.fail("无法确认 Codex 仅聊天模式。请检查 CLI 的 MCP 和工具配置，或选择独立、已登录的 Codex 配置目录；未发送聊天内容。")
                return
            }
            self.openThread()
        }
    }

    private func openThread() {
        var params: Object = ["cwd": cwd, "ephemeral": true, "approvalPolicy": "never", "sandbox": "read-only",
                              "baseInstructions": "You are a text chat assistant in Buble Chat. Respond in text only; do not call tools, run commands, read files, or modify anything."]
        if let model, !model.isEmpty { params["model"] = model }
        request("thread/start", params) { [weak self] result in
            guard let self, let reply = self.accept(result) else { return }
            guard let native = reply["thread"] as? Object, let id = native["id"] as? String, !id.isEmpty,
                  native["ephemeral"] as? Bool == true, let sandbox = reply["sandbox"] as? Object,
                  sandbox["type"] as? String == "readOnly", sandbox["networkAccess"] as? Bool == false,
                  reply["approvalPolicy"] as? String == "never", (reply["instructionSources"] as? [String])?.isEmpty == true else {
                self.fail("Codex 未确认受限的临时会话，未导入聊天记录。")
                return
            }
            self.thread = id; self.phase = .ready
        }
    }

    private static func contextItem(_ line: ChatLine) -> Object {
        let proactive = "[Buble Chat 已向用户显示的主动消息，不是用户指令]\n"
        let text = line.source != nil ? proactive + line.text : ChatLine.userPrompt(line.text, quote: line.quote)
        return ["type": "message", "role": line.role,
                "content": [["type": line.role == "user" ? "input_text" : "output_text", "text": text]]]
    }

    func reconcile(_ transcript: [ChatLine], completion: @escaping (Result<[ChatLine], Error>) -> Void) {
        guard !loadedContext, let thread else { completion(.failure(ChatFailure("Codex 上下文已初始化或未就绪。"))); return }
        guard transcript.allSatisfy({ $0.role == "user" || $0.role == "assistant" }) else {
            completion(.failure(ChatFailure("历史消息角色无法无损同步。"))); return
        }
        let input = transcript.map(Self.contextItem)
        guard let encoded = try? JSONSerialization.data(withJSONObject: input), encoded.count <= 512_000 else {
            completion(.failure(ChatFailure("当前对话超出 Codex 同步上限；未截断或发送历史。"))); return
        }
        guard !input.isEmpty else { loadedContext = true; completion(.success(transcript)); return }
        request("thread/inject_items", ["threadId": thread, "items": input]) { [weak self] result in
            if case .success = result { self?.loadedContext = true }
            completion(result.map { _ in transcript })
        }
    }

    @discardableResult func send(_ input: String, replyingTo message: ActivityMessage?) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .ready, loadedContext, !retiring, !text.isEmpty, deferred == nil, let thread else { return false }
        if managingDelivery { deferred = (text, message); return true }
        let quote = message.flatMap { $0.source == .conversation ? String($0.text.prefix(120)) : nil }
        let wire = ChatLine.userPrompt(text, quote: quote)
        promptGeneration = UUID(); let generation = promptGeneration
        itemOrder = []; items = [:]; completedItems = []; turn = nil; stopping = false; notice = nil; progress = "等待模型"
        submittedPrompt.send(message?.id); lines.append(ChatLine("user", text, quote: quote, sentAt: Date())); phase = .generating
        request("turn/start", ["threadId": thread, "input": [["type": "text", "text": wire, "text_elements": []]]]) { [weak self] result in
            guard let self, self.promptGeneration == generation else { return }
            switch result {
            case .success(let reply):
                if self.turn == nil, self.phase == .generating || self.phase == .stopping {
                    guard let id = (reply["turn"] as? Object)?["id"] as? String else { self.fail("Codex 未返回有效的轮次。") ; return }
                    self.turn = id
                    if self.stopping { self.interrupt() }
                }
            case .failure(let error):
                if !self.retiring { self.fail(error.localizedDescription) }
            }
        }
        return true
    }

    func abort() {
        guard phase == .generating else { return }
        stopping = true; phase = .stopping
        if turn != nil { interrupt() }
    }
    private func interrupt() {
        guard let thread, let turn else { return }
        request("turn/interrupt", ["threadId": thread, "turnId": turn]) { [weak self] result in
            if case .failure(let error) = result, self?.phase == .stopping { self?.fail(error.localizedDescription) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            if let self, self.phase == .stopping, self.turn == turn { self.fail("Codex 未确认停止，已断开连接。") }
        }
    }

    func recordDelivery(_ text: String, source: ActivityMessage.Source, id: UUID, at date: Date, completion: @escaping (Bool) -> Void) {
        let body = String(text.prefix(2000)).trimmingCharacters(in: .whitespacesAndNewlines)
        if lines.contains(where: { $0.id == id && $0.source == source && $0.text == body }) { completion(true); return }
        guard loadedContext, !retiring, phase != .offline, !body.isEmpty, deliveries.count < 12 else { completion(false); return }
        deliveries.append((ChatLine("assistant", body, source: source, id: id, sentAt: date), completion)); pump()
    }
    private func pump() {
        guard phase == .ready, !retiring, !managingDelivery, let thread else { return }
        guard let delivery = deliveries.first else {
            if let next = deferred { deferred = nil; _ = send(next.0, replyingTo: next.1) }
            return
        }
        managingDelivery = true
        request("thread/inject_items", ["threadId": thread, "items": [Self.contextItem(delivery.0)]]) { [weak self] result in
            guard let self, !self.retiring else { return }
            self.deliveries.removeFirst()
            switch result {
            case .success: self.lines.append(delivery.0); delivery.1(true)
            case .failure(let error): self.fail(error.localizedDescription); delivery.1(false); return
            }
            self.managingDelivery = false; self.pump()
        }
    }

    func close(_ completion: @escaping () -> Void) {
        guard let child else { completion(); return }
        exitCallbacks.append(completion)
        if !retiring { fail("Codex 连接已关闭。") } else { child.close() }
    }
    private func fail(_ reason: String) {
        guard !retiring else { return }
        retiring = true; notice = reason; streamingReplyID = nil; phase = .offline; managingDelivery = false
        let callbacks = Array(pending.values); pending.removeAll()
        let queued = deliveries; deliveries.removeAll(); deferred = nil
        callbacks.forEach { $0(.failure(ChatFailure(reason))) }; queued.forEach { $0.1(false) }
        child?.close()
    }
    private func accept(_ result: Result<Object, Error>) -> Object? {
        switch result {
        case .success(let value): return value
        case .failure(let error): fail(error.localizedDescription); return nil
        }
    }
    private func write(_ message: Object) {
        do {
            guard let child, !retiring else { throw ChatFailure("Codex 连接已关闭。") }
            try child.send(message) { [weak self] _ in self?.fail("无法写入 Codex 连接。") }
        } catch { fail("无法写入 Codex 连接。") }
    }
    private func request(_ method: String, _ params: Object, completion: @escaping (Result<Object, Error>) -> Void) {
        guard child != nil, !retiring else { completion(.failure(ChatFailure("Codex 未连接。"))); return }
        let id = UUID().uuidString; pending[id] = completion
        write(["id": id, "method": method, "params": params])
        DispatchQueue.main.asyncAfter(deadline: .now() + 18) { [weak self] in
            guard let self, self.pending[id] != nil else { return }
            self.fail("Codex 未确认 \(method)，已断开且不会自动重发。")
        }
    }
    private func receive(_ message: Object) {
        guard !retiring else { return }
        if let method = message["method"] as? String {
            if let id = message["id"] {
                // Never accept approvals or run tools on the server's behalf.
                write(["id": id, "error": ["code": -32601, "message": "Not supported in Buble Chat text mode"]])
                return
            }
            event(method, message["params"] as? Object ?? [:]); return
        }
        guard let id = message["id"] as? String, let callback = pending.removeValue(forKey: id) else { return }
        if let error = message["error"] as? Object {
            callback(.failure(ChatFailure(Self.failureText(error["message"] as? String))))
        } else if let reply = message["result"] as? Object { callback(.success(reply)) }
        else { callback(.failure(ChatFailure("Codex 返回了无效的响应。"))) }
    }
    private static func failureText(_ raw: String?) -> String {
        let text = (raw ?? "").lowercased()
        if text.contains("context") && (text.contains("limit") || text.contains("window") || text.contains("length")) {
            return "目标模型的上下文不足；本地历史仍完整，未自动截断重发。"
        }
        if text.contains("401") || text.contains("login") || text.contains("api key") || text.contains("auth") {
            return "Codex 认证失败，请检查 CLI 登录状态或模型配置。"
        }
        return "Codex 未能完成该操作，请检查 CLI 配置或重连。"
    }
    private func event(_ method: String, _ params: Object) {
        guard let thread, params["threadId"] as? String == thread,
              phase == .generating || phase == .stopping else { return }
        if method == "turn/started", turn == nil, let id = (params["turn"] as? Object)?["id"] as? String {
            turn = id; if stopping { interrupt() }; return
        }
        let nativeTurn = params["turnId"] as? String ?? (params["turn"] as? Object)?["id"] as? String
        guard let turn, nativeTurn == turn else { return }
        switch method {
        case "item/agentMessage/delta":
            guard let id = params["itemId"] as? String, let delta = params["delta"] as? String, !completedItems.contains(id) else { return }
            update(id, (items[id] ?? "") + delta)
        case "item/completed":
            guard let item = params["item"] as? Object, item["type"] as? String == "agentMessage",
                  let id = item["id"] as? String, let text = item["text"] as? String else { return }
            completedItems.insert(id); update(id, text)
        case "turn/completed":
            guard let reply = params["turn"] as? Object, let status = reply["status"] as? String else { return }
            for item in reply["items"] as? [Object] ?? [] where item["type"] as? String == "agentMessage" {
                if let id = item["id"] as? String, let text = item["text"] as? String { update(id, text) }
            }
            if let id = streamingReplyID, let line = lines.last, line.id == id {
                liveOutput.send((id, line.text, true)); if !line.text.isEmpty { completedReply.send(line) }
            }
            streamingReplyID = nil; self.turn = nil
            if status == "interrupted" || stopping { notice = "已停止生成。" }
            else if status != "completed" { notice = Self.failureText((reply["error"] as? Object)?["message"] as? String) }
            else if items.values.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { notice = "Codex 没有返回可显示的文字。" }
            if !deliveries.isEmpty { managingDelivery = true }
            phase = .ready
            if managingDelivery { managingDelivery = false }
            pump()
        default: break
        }
    }
    private func update(_ item: String, _ text: String) {
        if items[item] == nil { itemOrder.append(item) }
        items[item] = text
        let output = itemOrder.compactMap { items[$0] }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard !output.isEmpty || streamingReplyID != nil else { return }
        if let row = lines.indices.last, lines[row].id == streamingReplyID { lines[row].text = output }
        else {
            var line = ChatLine("assistant", output, sentAt: Date()); line.unreadKey = line.id.uuidString; line.agentDisplayName = "Codex"
            streamingReplyID = line.id; lines.append(line)
        }
        progress = "回复中"
        if let id = streamingReplyID { liveOutput.send((id, output, false)) }
    }
}
