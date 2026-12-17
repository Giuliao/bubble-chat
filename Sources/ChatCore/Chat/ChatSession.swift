import Foundation
import Combine

/// Owns user-visible identity and transcript; adapters own only their native protocol state.
public final class ChatSession: ChatAdapterState {
    public typealias Phase = ChatPhase
    public let root: URL
    private let environment: [String: String]
    private let registry: AgentRegistry
    public var availableAgents: [AgentRegistration] { registry.backends }
    @Published public private(set) var isDetectingAgents = false
    private var shellExecutables: [String: URL] = [:]
    private var didDetectAgents = false
    private var connectAfterDetection = false

    private var installedAgents: [AgentRegistration] {
        let config = try? Configuration.read(at: root)
        return registry.backends.filter { agent in
            guard let configuredPath = agent.configuredPath else { return true }
            let path = configuredPath(config)
            return AgentExecutable.locate(agent.id, override: path, environment: environment) != nil
                || (path?.isEmpty != false && shellExecutable(for: agent.id) != nil)
        }
    }
    public func isAgentInstalled(_ id: String) -> Bool { installedAgents.contains { $0.id == id } }
    private var preferredInstalledID: String {
        let installed = installedAgents
        return installed.first(where: { $0.id == registry.defaultID })?.id ?? installed.first?.id ?? ""
    }
    private var savedAgentID: String? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("agent-selection.json")) else { return nil }
        return try? JSONDecoder().decode(String.self, from: data)
    }

    private func shellExecutable(for id: String) -> URL? {
        shellExecutables[id].flatMap { AgentExecutable.isExecutable($0.path) ? $0 : nil }
    }

    /// Use the same lookup order for detection and launch. Only the selected CLI's
    /// directory is added to the child PATH; no other shell values are imported.
    public func agentLaunchEnvironment(for id: String) -> [String: String] {
        var env = environment
        let configured = registry.backends.first { $0.id == id }?.configuredPath?(try? Configuration.read(at: root))
        if configured?.isEmpty != false, AgentExecutable.locate(id, override: nil, environment: env) == nil,
           let executable = shellExecutable(for: id) {
            let directory = executable.deletingLastPathComponent().path
            if !directory.contains(":") {
                env["PATH"] = ([directory] + AgentExecutable.directories(env)).joined(separator: ":")
            }
        }
        return env
    }

    public func refreshAgentDiscovery() {
        refreshAgentDiscovery { LoginShellDiscovery.discover($0, environment: $1) }
    }

    func refreshAgentDiscovery(using discover: @escaping @Sendable ([String], [String: String]) -> [String: URL]) {
        guard !ending, !isDetectingAgents else { return }
        let config = try? Configuration.read(at: root)
        let missing = registry.backends.compactMap { agent -> String? in
            guard let path = agent.configuredPath, path(config)?.isEmpty != false,
                  AgentExecutable.locate(agent.id, override: nil, environment: environment) == nil else { return nil }
            return agent.id
        }
        didDetectAgents = true
        guard !missing.isEmpty else { objectWillChange.send(); shellExecutables = [:]; return }
        isDetectingAgents = true
        let env = environment
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = discover(missing, env)
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.ending else { return }
                self.shellExecutables = found
                self.isDetectingAgents = false
                if self.connectAfterDetection {
                    self.connectAfterDetection = false
                    self.connect()
                }
            }
        }
    }
    public var agentName: String { (active as? DSHChatAdapter)?.provider.chatName ?? registry.backends.first(where: { $0.id == agentID })?.name ?? (agentID.isEmpty ? "未连接" : agentID) }
    public var messagePlaceholder: String { "给 \(agentName.isEmpty ? "Agent" : agentName) 发消息…" }
    let committedRouteChanged = PassthroughSubject<Void, Never>()
    public var canUseConnectedRoute: Bool { !connectionNeedsReload || retainsPreviousDSHRoute }
    @Published public private(set) var agentID: String
    @Published public private(set) var currentSessionFile: URL?
    public let removedSession = PassthroughSubject<String, Never>()
    public var archive: SessionArchive { SessionArchive(root: root) }

    /// Read provider groups from a disposable ACP session, without sending a prompt or importing history.
    @discardableResult public func discoverDSHProviders(dshPath: String?, completion: @escaping (Result<[DSHProviderOption], Error>) -> Void) throws -> () -> Void {
        var configuration = try Configuration.prepare(at: root)
        configuration.dshPath = dshPath
        configuration.dshProvider = .official
        let probe = try DSHChatAdapter(root: root, environment: agentLaunchEnvironment(for: "dsh"), configuration: configuration)
        probe.loadCatalog(completion)
        return { probe.close {} }
    }
    @discardableResult public func discoverTraexModels(dshPath: String?, completion: @escaping (Result<[DSHModelOption], Error>) -> Void) throws -> () -> Void {
        try discoverDSHProviders(dshPath: dshPath) { result in
            completion(result.flatMap { providers in
                guard let traex = providers.first(where: { $0.id == .traex }) else {
                    return .failure(ChatFailure(DSHChatAdapter.traexCatalogFailure))
                }
                return .success(traex.models)
            })
        }
    }
    public func backgroundAgent(timeout: TimeInterval = 20, output: BackgroundAgent.Output = .shortLine) -> BackgroundAgent {
        BackgroundAgent(chat: self, timeout: timeout, output: output) { [weak self] in
            guard let self, let factory = self.registry.backends.first(where: { $0.id == self.agentID })?.makeBackground else {
                throw ChatFailure("当前后端不支持独立后台任务。")
            }
            let directory = self.root.appendingPathComponent("background/\(UUID().uuidString)", isDirectory: true)
            try DSHRuntime.makePrivate(directory.deletingLastPathComponent())
            try DSHRuntime.makePrivate(directory)
            do {
                if let dsh = self.active as? DSHChatAdapter { return try dsh.backgroundEngine(in: directory) }
                return try factory(self.root, self.agentLaunchEnvironment(for: self.agentID), directory)
            } catch { try? FileManager.default.removeItem(at: directory); throw error }
        }
    }
    public var canChangeSession: Bool { phase == .ready && !managingDelivery }
    private var active: (any ChatAdapter)?
    private var links = Set<AnyCancellable>()
    private var candidate: (any ChatAdapter)?
    private var handshake: AnyCancellable?
    private var attempt = UUID()
    private var ending = false
    private var stored: [ChatLine] = []
    private var persistenceFailure: String?
    @Published public private(set) var connectionNeedsReload = false
    private var retainsPreviousDSHRoute = false

    private var openingAgentID: String?
    private var pendingReloads = Set<String>()
    private var reloadScheduled = false

    public func applyConnectionChanges(for agents: Set<String>) {
        pendingReloads.formUnion(agents.filter { $0 == agentID || $0 == openingAgentID })
        if agents.contains(agentID) { retainsPreviousDSHRoute = false; connectionNeedsReload = true }
        schedulePendingReload()
    }

    private func schedulePendingReload() {
        guard pendingReloads.contains(agentID), !reloadScheduled, !ending else { return }
        reloadScheduled = true
        // Adapter publishers emit before assigning. Wait for phase/delivery state and transcript to settle.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadScheduled = false
            guard self.pendingReloads.contains(self.agentID) else { return }
            self.reloadAgent()
        }
    }

    public func reloadAgent() {
        guard !ending, candidate == nil, persistenceFailure == nil, canChangeSession || phase == .offline else { return }
        pendingReloads.remove(agentID) // A failed automatic attempt must not loop.
        connectionNeedsReload = true
        if let file = currentSessionFile { select(agentID, file: file) }
        else { connect() }
    }

    public func answerApproval(_ id: UUID, allow: Bool) {
        guard candidate == nil, !ending, phase == .generating else { return }
        (active as? any AgentApprovalAdapter)?.answerApproval(id, allow: allow)
    }

    public init(root: URL = Configuration.defaultRoot, environment: [String: String] = ProcessInfo.processInfo.environment,
                registry: AgentRegistry = .standard) {
        self.root = root; self.environment = environment; self.registry = registry
        agentID = ""
        super.init()
        agentID = preferredInstalledID
        if let id = savedAgentID, isAgentInstalled(id) { agentID = id }
    }

    public func connect() {
        guard phase == .offline, candidate == nil, !ending else { return }
        do {
            _ = try Configuration.prepare(at: root)
            if !didDetectAgents { refreshAgentDiscovery() }
            let saved = savedAgentID
            // A saved terminal-only CLI gets a chance before selecting a fallback.
            if isDetectingAgents && (saved.map { !isAgentInstalled($0) } ?? !isAgentInstalled(registry.defaultID)) {
                connectAfterDetection = true
                return
            }
            let target: String
            if currentSessionFile != nil, isAgentInstalled(agentID) { target = agentID }
            else { target = saved.flatMap { isAgentInstalled($0) ? $0 : nil } ?? preferredInstalledID }
            guard !target.isEmpty else { notice = "未检测到受支持的 Agent CLI。请先安装，或在「Agent 连接」重新检测或填写可执行文件路径。"; return }
            let file = try archive.savedActive() ?? archive.list().first?.file ?? archive.makeEmpty()
            select(target, file: file)
        } catch { notice = error.localizedDescription }
    }

    @discardableResult public func switchAgent(_ id: String) -> Bool {
        guard !ending, candidate == nil, persistenceFailure == nil,
              (canChangeSession || phase == .offline), registry.backends.contains(where: { $0.id == id }) else { return false }
        if id == agentID, phase == .ready { return true }
        do {
            _ = try Configuration.prepare(at: root)
            let file = try currentSessionFile ?? archive.savedActive() ?? archive.list().first?.file ?? archive.makeEmpty()
            connectAfterDetection = false
            select(id, file: file)
            return true
        } catch { notice = error.localizedDescription; return false }
    }

    private func select(_ id: String, file: URL) {
        let previous = active
        do {
            guard let registrar = registry.backends.first(where: { $0.id == id }) else { throw ChatFailure("未注册的聊天后端。") }
            let transcript = try archive.canonicalTranscript(for: file)
            let adapter = try registrar.make(root, agentLaunchEnvironment(for: id))
            attempt = UUID(); let token = attempt
            openingAgentID = id; pendingReloads.remove(id)
            candidate = adapter; phase = .connecting; notice = nil
            try adapter.open(file)
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self, weak adapter] in
                guard let self, let adapter, self.attempt == token, self.candidate === adapter else { return }
                self.reject("连接或同步超时，未切换聊天后端。", previous: self.active)
            }
            handshake = adapter.state.$phase.receive(on: DispatchQueue.main).sink { [weak self, weak adapter] value in
                guard let self, let adapter, self.attempt == token, self.candidate === adapter else { return }
                if value == .offline {
                    self.reject(adapter.state.notice ?? "Agent 连接失败。", previous: previous)
                } else if value == .ready {
                    self.handshake?.cancel(); self.handshake = nil
                    let finish: (Result<[ChatLine], Error>) -> Void = { [weak self, weak adapter] result in
                        guard let self, let adapter, self.attempt == token, self.candidate === adapter else { return }
                        do {
                            let synchronized = try result.get()
                            guard synchronized.starts(with: transcript) else { throw ChatFailure("后端未保留完整的本地对话，已取消切换。") }
                            guard adapter.state.phase == .ready else { throw ChatFailure("Agent 未就绪。") }
                            try self.archive.saveCanonical(synchronized, for: file)
                            if self.currentSessionFile != file { try self.archive.remember(file) }
                            if id != self.agentID {
                                try JSONEncoder().encode(id).write(to: self.root.appendingPathComponent("agent-selection.json"), options: .atomic)
                            }
                            self.candidate = nil; self.openingAgentID = nil; self.links.removeAll(); self.active = adapter
                            self.retainsPreviousDSHRoute = false
                            if let old = previous as? DSHChatAdapter, let new = adapter as? DSHChatAdapter,
                               old.changesModelRoute(to: new) { self.committedRouteChanged.send() }
                            self.pendingReloads = self.pendingReloads.intersection([id])
                            self.agentID = id; self.currentSessionFile = file; self.connectionNeedsReload = self.pendingReloads.contains(id)
                            self.stored = synchronized; adapter.state.lines = synchronized; self.lines = synchronized
                            self.attach(adapter); previous?.close { _ = previous }; self.schedulePendingReload()
                        } catch { self.reject(error.localizedDescription, previous: previous) }
                    }
                    if let contextual = adapter as? any ChatContextAdapter { contextual.reconcile(transcript, completion: finish) }
                    else if transcript.isEmpty { finish(.success([])) }
                    else { finish(.failure(ChatFailure("此后端不能无损接续当前对话。"))) }
                }
            }
        } catch { reject(error.localizedDescription, previous: previous) }
    }

    private func reject(_ reason: String, previous: (any ChatAdapter)?) {
        handshake?.cancel(); handshake = nil
        let failed = candidate; candidate = nil; openingAgentID = nil; failed?.close { _ = failed }
        pendingReloads = pendingReloads.intersection([agentID])
        if connectionNeedsReload, pendingReloads.isEmpty, previous?.state.phase == .ready,
           let old = previous as? DSHChatAdapter, let attempted = failed as? DSHChatAdapter {
            retainsPreviousDSHRoute = old.permitsRouteFallback(to: attempted)
        }
        phase = previous?.state.phase ?? .offline
        notice = retainsPreviousDSHRoute ? "\(reason) 仍在使用\(agentName)。" : reason
        schedulePendingReload()
    }

    private func attach(_ adapter: any ChatAdapter) {
        let state = adapter.state
        state.$phase.sink { [weak self, weak state] phase in
            guard let self, let state, self.candidate == nil else { return }
            if phase == .offline || phase == .ready || (phase == .generating && state.streamingReplyID == nil) {
                self.persist(state.lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            }
            self.phase = phase
            self.schedulePendingReload()
        }.store(in: &links)
        state.$lines.sink { [weak self] in self?.lines = $0 }.store(in: &links)
        state.$notice.sink { [weak self] in if self?.persistenceFailure == nil { self?.notice = $0 } }.store(in: &links)
        state.$progress.removeDuplicates().sink { [weak self] in self?.progress = $0 }.store(in: &links)
        state.$reasoningWindow.sink { [weak self] in self?.reasoningWindow = $0 }.store(in: &links)
        state.$streamingReplyID.sink { [weak self] in self?.streamingReplyID = $0 }.store(in: &links)
        state.$managingDelivery.sink { [weak self] busy in
            self?.managingDelivery = busy
            if !busy { self?.schedulePendingReload() }
        }.store(in: &links)
        state.$approval.sink { [weak self] in self?.approval = $0 }.store(in: &links)
        state.liveOutput.sink { [weak self] in self?.liveOutput.send($0) }.store(in: &links)
        state.desktopStatus.sink { [weak self] in self?.desktopStatus.send($0) }.store(in: &links)
        state.sendFailure.sink { [weak self] reason in
            guard let self, !self.ending, self.candidate == nil else { return }
            self.sendFailure.send("\(self.agentName) 回复未完成：\(reason) 未自动重发。")
        }.store(in: &links)
        state.completedReply.sink { [weak self, weak state] line in
            if let state { self?.persist(state.lines) }
            self?.completedReply.send(line)
        }.store(in: &links)
        state.submittedPrompt.sink { [weak self] in self?.submittedPrompt.send($0) }.store(in: &links)
    }

    private func persist(_ transcript: [ChatLine]) {
        guard let file = currentSessionFile, transcript != stored else { return }
        do { try archive.saveCanonical(transcript, for: file); stored = transcript; persistenceFailure = nil }
        catch { persistenceFailure = "无法保存本地聊天记录，已暂停发送和切换。"; notice = persistenceFailure }
    }

    @discardableResult public func send(_ input: String, replyingTo message: ActivityMessage? = nil) -> Bool {
        guard !ending, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let reason: String
        if persistenceFailure != nil { reason = "无法保存本地聊天记录，发送已暂停。" }
        else if phase == .connecting || candidate != nil { reason = "正在连接或同步会话，等连接就绪后再试。" }
        else if phase == .generating || phase == .stopping { reason = "上一轮还未结束，请稍后再试。" }
        else if phase != .ready {
            if let cause = AgentFailureReason.classify(notice), cause != .unknown, cause != .disconnected {
                reason = cause.summary
            } else {
                reason = "聊天后端未连接，请先重连。"
            }
        }
        else if !canUseConnectedRoute { reason = "连接设置已变更，请重新连接。" }
        else {
            guard active?.send(input, replyingTo: message) != true else { return true }
            reason = AgentFailureReason.classify(active?.state.notice)?.summary ?? "后端暂未接受这条消息，请重连或稍后再试。"
        }
        sendFailure.send("消息未发送：\(reason) 未自动重发。")
        return false
    }
    public func abort() { if candidate == nil { active?.abort() } }
    public func recordDelivery(_ text: String, source: ActivityMessage.Source, id: UUID, at date: Date = Date(), completion: @escaping (Bool) -> Void) {
        guard candidate == nil, persistenceFailure == nil, let active = active as? any ChatDeliveryAdapter else { completion(false); return }
        active.recordDelivery(text, source: source, id: id, at: date) { [weak self, weak active] ok in
            if ok, let self, let active { self.persist(active.state.lines); completion(self.persistenceFailure == nil) }
            else { completion(false) }
        }
    }
    public func newSession() {
        guard canChangeSession, persistenceFailure == nil else { return }
        do { select(agentID, file: try archive.makeEmpty()) }
        catch { notice = error.localizedDescription }
    }
    public func resume(_ conversation: SavedConversation) {
        guard canChangeSession, persistenceFailure == nil, let file = archive.validFile(conversation.file), file != currentSessionFile else { return }
        select(agentID, file: file)
    }
    public func canTrashHistory(_ conversation: SavedConversation) -> Bool {
        (phase == .offline || canChangeSession) && conversation.file != currentSessionFile
    }
    public func trashHistory(_ conversation: SavedConversation) throws {
        guard canTrashHistory(conversation) else { throw ChatFailure("不能删除当前或正在切换的会话。") }
        try archive.trashLogical(conversation, protecting: currentSessionFile)
        removedSession.send(conversation.file.lastPathComponent)
    }
    public func close(_ completion: @escaping () -> Void) {
        if let active { persist(active.state.lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) }
        ending = true; attempt = UUID(); handshake?.cancel(); handshake = nil
        let adapters = [candidate, active].compactMap { $0 }; candidate = nil; active = nil
        var remaining = adapters.count
        if remaining == 0 { completion(); return }
        adapters.forEach { adapter in adapter.close { _ = adapter; remaining -= 1; if remaining == 0 { completion() } } }
    }
}
