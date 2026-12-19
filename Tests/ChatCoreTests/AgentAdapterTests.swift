import Foundation
import Testing
@testable import ChatCore

@MainActor struct AgentAdapterTests {
    private final class Fixture: ChatAdapterState, ChatContextAdapter {
        var state: ChatAdapterState { self }
        var imported: [ChatLine] = []
        var aborts = 0
        var pending: ((Result<[ChatLine], Error>) -> Void)?
        func open(_ file: URL) { phase = .ready }
        func reconcile(_ transcript: [ChatLine], completion: @escaping (Result<[ChatLine], Error>) -> Void) {
            imported = transcript; pending = completion
        }
        func send(_ input: String, replyingTo: ActivityMessage?) -> Bool {
            lines.append(ChatLine("user", input)); phase = .generating
            let row = ChatLine("assistant", "模拟回复")
            lines.append(row); liveOutput.send((row.id, row.text, false)); return true
        }
        func abort() { aborts += 1; phase = .ready }
        func close(_ completion: @escaping () -> Void) { pending = nil; completion() }
        func accept() { let callback = pending; pending = nil; callback?(.success(imported)) }
        func reject() { let callback = pending; pending = nil; callback?(.failure(ChatFailure("无法保留完整上下文"))) }
    }

    private func wait(_ check: () -> Bool) async throws {
        let clock = ContinuousClock(), end = clock.now + .seconds(12)
        while !check() {
            guard clock.now < end else { throw ChatFailure("测试等待超时") }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
    private func fixtureCLI(in root: URL) throws -> URL {
        let original = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/mock-codex.py")
        let copy = root.appendingPathComponent("mock-codex")
        try FileManager.default.copyItem(at: original, to: copy)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: copy.path)
        return copy
    }
    @Test func outgoingFailuresAreRedactedAndDoNotBecomeChatMessages() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var config = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        config.codexPath = try fixtureCLI(in: root).path
        try config.saveConnection(at: root)
        let codex = try #require(AgentRegistry.standard.backends.first { $0.id == "codex" })
        let chat = ChatSession(root: root, registry: .init(backends: [codex], defaultID: codex.id))
        defer { chat.close {} }
        var alerts: [String] = [], replies: [ChatLine] = []
        let failure = chat.sendFailure.sink { alerts.append($0) }
        let reply = chat.completedReply.sink { replies.append($0) }
        defer { failure.cancel(); reply.cancel() }
        #expect(!chat.send(" "))
        #expect(alerts.isEmpty)
        #expect(!chat.send("离线提交"))
        #expect(alerts.count == 1 && alerts.last?.contains("未连接") == true)
        #expect(chat.lines.isEmpty)
        chat.connect(); try await wait { chat.phase == .ready }
        #expect(chat.send("fixture-rate-limited"))
        try await wait { chat.phase == .ready && alerts.count == 2 }
        #expect(alerts.last?.contains("限流") == true)
        #expect(chat.send("cancel-demo")); try await wait { chat.lines.last?.text == "准备" }
        chat.abort(); try await wait { chat.phase == .ready }
        #expect(alerts.count == 2)
        #expect(chat.send("fixture-rejected"))
        try await wait { chat.phase == .offline && alerts.count == 3 }
        #expect(alerts.last?.contains("认证") == true)
        #expect(alerts.allSatisfy { $0.contains("未自动重发") && !$0.contains("fixture-") })
        #expect(replies.isEmpty)
        #expect(chat.lines.allSatisfy { $0.source != .sendFailure && !$0.text.contains("fixture-sensitive-value") })
    }

    @Test func registeringThirdAdapterNeedsNoSessionSpecialCases() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = SessionArchive(root: root)
        let untouched = try archive.makeEmpty(), current = try archive.makeEmpty()
        let rows = [ChatLine("user", "当前主会话"), ChatLine("assistant", "原回复")]
        try archive.saveCanonical([ChatLine("user", "不能带过去")], for: untouched)
        try archive.saveCanonical(rows, for: current); try archive.remember(current)
        let first = Fixture(), second = Fixture(), failed = Fixture()
        let registry = AgentRegistry(backends: [
            .init(id: "original", name: "Original") { _, _ in first },
            .init(id: "third", name: "Third CLI") { _, _ in second },
            .init(id: "broken", name: "Broken") { _, _ in failed }
        ], defaultID: "original")
        let chat = ChatSession(root: root, registry: registry)
        chat.connect(); try await wait { first.pending != nil }; first.accept()
        #expect(chat.phase == .ready && chat.messagePlaceholder == "给 Original 发消息…")
        #expect(chat.switchAgent("broken")); try await wait { failed.pending != nil }; failed.reject()
        #expect(chat.agentID == "original" && chat.phase == .ready && chat.lines == rows)
        #expect(chat.messagePlaceholder == "给 Original 发消息…")
        #expect(chat.switchAgent("third")); try await wait { second.pending != nil }
        #expect(second.imported == rows && chat.currentSessionFile == current)
        #expect(!chat.send("同步中不能发送")); second.accept()
        var deltas: [String] = []
        let observation = chat.liveOutput.sink { deltas.append($0.text) }; defer { observation.cancel() }
        #expect(chat.phase == .ready && chat.agentID == "third")
        #expect(chat.messagePlaceholder == "给 Third CLI 发消息…")
        #expect(chat.send("下一轮")); chat.abort()
        #expect(second.aborts == 1 && deltas == ["模拟回复"])
        #expect(try archive.canonicalTranscript(for: untouched).map(\.text) == ["不能带过去"])
        #expect(ChatSession(root: root, registry: registry).agentID == "third")
        chat.close {}
    }

    @Test func connectionChangesWaitForCurrentTurnAndReloadOnlyOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = Fixture(), second = Fixture()
        var opens = 0
        let registry = AgentRegistry(backends: [.init(id: "main", name: "Main") { _, _ in
            opens += 1
            return opens == 1 ? first : second
        }], defaultID: "main")
        let chat = ChatSession(root: root, registry: registry)
        defer { chat.close {} }
        chat.connect(); try await wait { first.pending != nil }; first.accept()
        let session = chat.currentSessionFile
        #expect(chat.send("保留这一轮"))
        chat.applyConnectionChanges(for: ["main"])
        chat.applyConnectionChanges(for: ["main"])
        await Task.yield()
        #expect(opens == 1 && chat.phase == .generating && chat.connectionNeedsReload)
        first.phase = .ready
        try await wait { second.pending != nil }
        #expect(second.imported.map(\.text) == ["保留这一轮", "模拟回复"])
        second.accept()
        #expect(opens == 2 && chat.phase == .ready && !chat.connectionNeedsReload)
        #expect(chat.currentSessionFile == session)
    }

    @Test func backgroundFollowsCommittedBackendAndDropsLateOutput() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var config = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        config.codexPath = try fixtureCLI(in: root).path
        config.codexPermission = .fullAccess
        try config.saveConnection(at: root)
        let foreground = Fixture(), pending = BackgroundFixture()
        let first = AgentRegistration(id: "fixture", name: "Fixture", make: { _, _ in foreground }, background: { _, _, directory in
            try FileManager.default.removeItem(at: directory)
            return pending
        })
        let codex = try #require(AgentRegistry.standard.backends.first { $0.id == "codex" })
        let chat = ChatSession(root: root, registry: .init(backends: [first, codex], defaultID: first.id))
        defer { chat.close {} }
        chat.connect(); try await wait { foreground.pending != nil }; foreground.accept()
        let advisor = chat.backgroundAgent(output: .structured)
        defer { advisor.cancel() }
        var received: [String?] = []
        #expect(advisor.request(prompt: "first", notifyOnCancel: true) { received.append($0) })
        #expect(pending.prompt == "first")
        #expect(chat.switchAgent("codex")); try await wait { chat.agentID == "codex" && chat.phase == .ready }
        #expect(pending.cancelled && received == [nil])
        pending.finish?("late result")
        #expect(received == [nil])
        let transcript = chat.lines
        #expect(advisor.request(prompt: "后台摘要") { received.append($0) })
        try await wait { received.count == 2 }
        #expect(received.last == "Codex 回复")
        #expect(chat.lines == transcript && chat.approval == nil)
    }

    @Test func backgroundTimeoutStartsAfterThePromptIsQueued() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let foreground = Fixture(), pending = BackgroundFixture()
        let backend = AgentRegistration(id: "fixture", name: "Fixture", make: { _, _ in foreground }, background: { _, _, directory in
            try FileManager.default.removeItem(at: directory)
            return pending
        })
        let chat = ChatSession(root: root, registry: .init(backends: [backend], defaultID: backend.id))
        defer { chat.close {} }
        chat.connect(); try await wait { foreground.pending != nil }; foreground.accept()
        let advisor = chat.backgroundAgent(timeout: 0.3, output: .shortLine)
        defer { advisor.cancel() }
        var received: [String?] = [], statuses: [String] = []
        #expect(advisor.request(prompt: "慢启动", trace: { statuses.append($0) }) { received.append($0) })
        // A cold CLI start slower than the reply timeout must not be cut off.
        try await Task.sleep(for: .milliseconds(600))
        #expect(received.isEmpty)
        pending.emit("prompt_queued")
        try await wait { !received.isEmpty }
        #expect(statuses.contains("prompt_queued") && received == [nil])
    }

    private final class BackgroundFixture: BackgroundEngine {
        var prompt: String?, finish: ((String?) -> Void)?, cancelled = false
        private var trace: ((String) -> Void)?
        func request(prompt: String, trace: @escaping (String) -> Void, notifyOnCancel: Bool, completion: @escaping (String?) -> Void) -> Bool {
            self.prompt = prompt; self.trace = trace; finish = completion; return true
        }
        func emit(_ status: String) { trace?(status) }
        func cancel() { cancelled = true }
    }

    @Test func codexProtocolImportsFullContextAndRecoversWithoutBubbles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var config = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        config.codexPath = try fixtureCLI(in: root).path; try config.saveConnection(at: root)
        let archive = SessionArchive(root: root), file = try archive.makeEmpty()
        let original = [ChatLine("user", "第一条旧消息"), ChatLine("assistant", "PI 历史回复")]
        try archive.saveCanonical(original, for: file); try archive.remember(file)
        var chat = ChatSession(root: root)
        defer { chat.close {} }
        #expect(chat.messagePlaceholder == "给 Pi 发消息…")
        #expect(chat.switchAgent("codex"))
        try await wait { chat.phase != .connecting }
        #expect(chat.phase == .ready, Comment(rawValue: chat.notice ?? "")); #expect(chat.lines == original)
        #expect(chat.messagePlaceholder == "给 Codex 发消息…")
        var delivery: Bool?
        let id = UUID()
        let deliveryDate = Date(timeIntervalSince1970: 1_700_000_000)
        chat.recordDelivery("RSS 测试推送", source: .rss, id: id, at: deliveryDate) { delivery = $0 }
        #expect(chat.send("语音续聊"))
        try await wait { delivery != nil && chat.phase != .generating && !chat.managingDelivery }
        #expect(delivery == true && chat.lines.last?.text == "上下文正确")
        #expect(chat.lines.first(where: { $0.id == id })?.sentAt == deliveryDate)
        #expect(chat.lines.suffix(2).allSatisfy { $0.sentAt != nil })
        #expect(try archive.containsDelivery(id, source: .rss, named: file.lastPathComponent))
        #expect(chat.send("cancel-demo")); try await wait { chat.lines.last?.text == "准备" }
        chat.abort(); try await wait { chat.phase == .ready }
        #expect(chat.notice == "已停止生成。")
        let transcript = chat.lines
        var closed = false; chat.close { closed = true }; try await wait { closed }
        chat = ChatSession(root: root)
        var replayed = false
        let listener = chat.liveOutput.sink { _ in replayed = true }; defer { listener.cancel() }
        chat.connect(); try await wait { chat.phase != .connecting }
        #expect(chat.agentID == "codex" && chat.phase == .ready && chat.lines == transcript && !replayed)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BUBBLE_TEST_CODEX"] != nil))
    func realCodexAcceptsBothPermissionModesAndImportsWithoutCallingAModel() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var config = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        config.codexPath = ProcessInfo.processInfo.environment["BUBBLE_TEST_CODEX"]
        try config.saveConnection(at: root)
        try CodexSetup.prepare(at: root, environment: ["HOME": root.path, "PATH": "/usr/bin:/bin"])
        let archive = SessionArchive(root: root), file = try archive.makeEmpty()
        let original = [ChatLine("user", "fixture question"), ChatLine("assistant", "fixture answer")]
        try archive.saveCanonical(original, for: file); try archive.remember(file)
        let chat = ChatSession(root: root, environment: ["HOME": root.path, "PATH": "/usr/bin:/bin"])
        defer { chat.close {} }
        #expect(chat.switchAgent("codex"))
        try await wait { chat.phase != .connecting }
        #expect(chat.phase == .ready, Comment(rawValue: chat.notice ?? ""))
        #expect(chat.agentID == "codex" && chat.lines == original)
        config = try Configuration.prepare(at: root)
        config.codexPermission = .fullAccess; try config.saveConnection(at: root)
        chat.applyConnectionChanges(for: ["codex"])
        #expect(!chat.send("permission mode not applied"))
        try await wait { chat.phase == .ready && !chat.connectionNeedsReload }
        #expect(chat.phase == .ready && !chat.connectionNeedsReload, Comment(rawValue: chat.notice ?? ""))
        #expect(chat.currentSessionFile == file && chat.lines == original)
        var closed = false; chat.close { closed = true }; try await wait { closed }
    }

    @Test func codexApprovalsAreOneShotAndOnlyFullAccessSkipsThem() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var config = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        config.codexPath = try fixtureCLI(in: root).path; try config.saveConnection(at: root)
        let chat = ChatSession(root: root)
        defer { chat.close {} }
        #expect(chat.switchAgent("codex"))
        try await wait { chat.phase == .ready }
        let file = chat.currentSessionFile
        #expect(chat.send("approval-demo"))
        try await wait { chat.approval != nil }
        let first = try #require(chat.approval)
        #expect(first.details.contains("pwd"))
        chat.answerApproval(UUID(), allow: true)
        #expect(chat.approval == first)
        chat.answerApproval(first.id, allow: false)
        try await wait { chat.phase == .ready }
        #expect(chat.lines.last?.text == "已拒绝" && chat.approval == nil)
        #expect(chat.send("approval-demo"))
        try await wait { chat.approval != nil }
        chat.answerApproval(first.id, allow: true)
        let second = try #require(chat.approval)
        chat.answerApproval(second.id, allow: true)
        try await wait { chat.phase == .ready }
        #expect(chat.lines.last?.text == "已允许" && chat.approval == nil)
        let transcript = chat.lines
        config.codexPermission = .fullAccess; try config.saveConnection(at: root)
        chat.applyConnectionChanges(for: ["codex"])
        try await wait { chat.phase == .ready && !chat.connectionNeedsReload }
        #expect(chat.currentSessionFile == file && chat.lines == transcript)
        #expect(chat.send("approval-demo"))
        try await wait { chat.phase == .ready }
        #expect(chat.lines.last?.text == "不要求审批" && chat.approval == nil)
    }

    @Test func rejectsPermissionMismatchBeforeSyncing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var config = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        config.codexPath = try fixtureCLI(in: root).path; try config.saveConnection(at: root)
        let chat = ChatSession(root: root, environment: ["BUBBLE_FIXTURE_MISMATCH": "1"])
        #expect(chat.switchAgent("codex"))
        try await wait { chat.phase != .connecting }
        #expect(chat.agentID == "pi" && chat.phase == .offline)
        #expect(chat.notice?.contains("未导入聊天记录") == true)
        chat.close {}
    }
}
