import Foundation
import Testing
@testable import ChatCore

@MainActor struct DSHIntegrationTests {
    private func wait(_ name: String, chat: ChatSession? = nil, until ready: () -> Bool) async throws {
        let expiry = Date().addingTimeInterval(25)
        while !ready() {
            guard Date() < expiry else { throw ChatFailure("\(name) 超时：\(chat?.notice ?? "无错误")") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @Test func savesDSHSettingsAndIsolatedCredentialSeparately() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        var c = try Configuration.prepare(at: root)
        c.dshModel = "deepseek-v4-pro"; c.dshPermission = .fullAccess; c.piPath = "/pi"; c.codexPath = "/codex"
        try c.saveConnection(at: root)
        try DSHRuntime.saveKey("fixture-dummy-key", at: root)
        let credentials = DSHRuntime.home(root).appendingPathComponent("bubble-credentials.json")
        #expect((try fm.attributesOfItem(atPath: credentials.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(!(try String(contentsOf: root.appendingPathComponent("app.json"), encoding: .utf8)).contains("fixture-dummy-key"))
        #expect(try Configuration.prepare(at: root) == c)
        try DSHRuntime.removeKey(at: root)
        #expect(!DSHRuntime.hasSavedKey(at: root))
    }

    @Test func reasoningKeepsNewestBlocksAfterReachingLimit() {
        var window = TurnReasoningWindow()
        let first = String(repeating: "甲", count: 7_997)
        window.append(first)
        window.append("乙")
        #expect(window.text == first + "\n\n乙")
        #expect(!window.hasOmittedPrefix)
        for block in ["丙", "最新片段"] {
            let expected = String((window.text + "\n\n" + block).suffix(8_000))
            window.append(block)
            #expect(window.text == expected)
            #expect(window.hasOmittedPrefix)
        }
    }

    @Test func oversizedFirstThoughtKeepsWholeCharacters() {
        var window = TurnReasoningWindow()
        let latest = String(repeating: "👩🏽‍💻", count: 8_000)
        window.append("旧" + latest)
        #expect(window.text == latest)
        #expect(window.hasOmittedPrefix)
        window = .init()
        window.append("新一轮")
        #expect(window.text == "新一轮")
        #expect(!window.hasOmittedPrefix)
    }

    @Test func generationPromptsAreNotCutByARequestDeadline() {
        #expect(DSHChatAdapter.requestTimeout(for: "session/prompt") == nil)
        #expect(DSHChatAdapter.requestTimeout(for: "initialize") == 18)
        #expect(DSHChatAdapter.requestTimeout(for: "session/new") == 18)
        #expect(DSHChatAdapter.requestTimeout(for: "session/close") == 2)
    }

    @Test func resolvesSystemDSHAndDoesNotFallBackFromInvalidOverride() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let userBin = home.appendingPathComponent(".local/bin")
        let pathBin = home.appendingPathComponent("from-path")
        let fallbackBin = home.appendingPathComponent("fallback")
        for dir in [userBin, pathBin, fallbackBin] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: dir.appendingPathComponent("dsh"), withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
        }
        let env = ["PATH": "relative:\(pathBin.path)"]
        let userDSH = userBin.appendingPathComponent("dsh"), pathDSH = pathBin.appendingPathComponent("dsh")
        #expect(try DSHRuntime.resolveExecutable(userDSH.path, environment: env, homeDirectory: home) == userDSH)
        #expect(try DSHRuntime.resolveExecutable(nil, environment: env, homeDirectory: home) == pathDSH)
        #expect(try DSHRuntime.resolveExecutable(nil, environment: [:], homeDirectory: home) == userDSH)
        #expect(throws: ChatFailure.self) { try DSHRuntime.resolveExecutable("/nonexistent/dsh", environment: env, homeDirectory: home) }
        try fm.removeItem(at: userDSH)
        #expect(try DSHRuntime.resolveExecutable(nil, environment: [:], homeDirectory: home, fallbackDirectories: [fallbackBin.path]) == fallbackBin.appendingPathComponent("dsh"))
        #expect(throws: ChatFailure.self) { try DSHRuntime.resolveExecutable(nil, environment: [:], homeDirectory: home, fallbackDirectories: []) }
    }

    @Test func incompatibleSystemDSHLeavesCurrentBackendAndHistoryIntact() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = try Configuration.prepare(at: root)
        defer { try? fm.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: bin.appendingPathComponent("dsh"), withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
        let archive = SessionArchive(root: root), file = try archive.makeEmpty()
        let transcript = [ChatLine("user", "已存在的问题"), ChatLine("assistant", "已存在的回复")]
        try archive.remember(file); try archive.saveCanonical(transcript, for: file)
        let local = AgentRegistration(id: "fixture", name: "Fixture") { _,_ in DSHPreviousFixture() }
        let backend = try #require(AgentRegistry.standard.backends.first { $0.id == "dsh" })
        let registry = AgentRegistry(backends: [local, backend], defaultID: local.id)
        let chat = ChatSession(root: root, environment: ["HOME": root.path, "PATH": bin.path], registry: registry)
        defer { chat.close {} }
        chat.connect(); try await wait("原后端", chat: chat) { chat.phase == .ready }
        #expect(chat.switchAgent("dsh"))
        try await wait("不兼容提示", chat: chat) { chat.phase == .ready && chat.notice != nil }
        #expect(chat.notice?.contains("ACP") == true)
        #expect(chat.agentID == local.id)
        #expect(chat.lines == transcript)
        #expect(try archive.canonicalTranscript(for: file) == transcript)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BUBBLE_TEST_DSH"] != nil))
    func readsOnlyExistingTerminalAPIKeyWithoutWritingStore() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try DSHRuntime.makePrivate(temp)
        defer { try? fm.removeItem(at: temp) }
        let entry = try #require(ProcessInfo.processInfo.environment["BUBBLE_TEST_DSH"].map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() })
        let store = temp.appendingPathComponent(".credentials.yaml")
        let fixture = Data("version: 1\nrefs:\n  DEEPSEEK_API_KEY: fake-terminal-key\n  OTHER_KEY: never-shared\n".utf8)
        #expect(fm.createFile(atPath: store.path, contents: fixture, attributes: [.posixPermissions: 0o600]))
        let bridge = Bundle.module.url(forResource: "bubble-dsh", withExtension: "mjs")
        let script = """
        import { chmod } from 'node:fs/promises';
        import { pathToFileURL } from 'node:url';
        const [bridge, store, cli, directory] = process.argv.slice(1);
        const { apply } = await import(pathToFileURL(bridge));
        let cleanup, appKey;
        const credentials = { resolve: async () => appKey, describe: async () => ({ configured: !!appKey }) };
        apply({ credentials, on() {}, effect(fn) { cleanup = fn(); } }, { directory, terminalCredentials: store, cliEntry: cli });
        try {
          if ((await credentials.resolve('DEEPSEEK_API_KEY'))?.value !== 'fake-terminal-key') process.exitCode = 1;
          if (await credentials.resolve('OTHER_KEY') !== undefined) process.exitCode = 2;
          if ((await credentials.describe('DEEPSEEK_API_KEY')).writable !== false) process.exitCode = 3;
          appKey = { value: 'explicit-override' };
          if ((await credentials.resolve('DEEPSEEK_API_KEY'))?.value !== 'explicit-override') process.exitCode = 4;
          appKey = undefined;
          await chmod(store, 0o644);
          if (await credentials.resolve('DEEPSEEK_API_KEY') !== undefined) process.exitCode = 5;
        } finally { cleanup(); }
        """
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", "--input-type=module", "-e", script, try #require(bridge).path, store.path, entry.path, temp.path]
        process.environment = ["PATH": DSHRuntime.path(ProcessInfo.processInfo.environment)]
        try process.run(); process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(try Data(contentsOf: store) == fixture)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BUBBLE_TEST_DSH"] != nil))
    func switchReadModelContextDeliverCancelAndReopen() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString), root = temp.appendingPathComponent("app")
        var c = try Configuration.prepare(at: root)
        defer { try? fm.removeItem(at: temp) }
        let installedDSH = try #require(ProcessInfo.processInfo.environment["BUBBLE_TEST_DSH"].map { URL(fileURLWithPath: $0) })
        let userBin = temp.appendingPathComponent(".local/bin")
        try fm.createDirectory(at: userBin, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: userBin.appendingPathComponent("dsh"), withDestinationURL: installedDSH)
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let server = Process(); server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = [project.appendingPathComponent("scripts/test-dsh-provider.py").path, temp.path]; try server.run()
        defer { if server.isRunning { server.terminate(); server.waitUntilExit() } }
        let portFile = temp.appendingPathComponent("port"), requests = temp.appendingPathComponent("requests.jsonl")
        try await wait("回环服务") { fm.fileExists(atPath: portFile.path) }
        let port = try String(contentsOf: portFile, encoding: .utf8)
        let env = ["HOME": temp.path, "TMPDIR": temp.path, "DEEPSEEK_API_KEY": "fixture-dummy-key", "DEEPSEEK_BASE_URL": "http://127.0.0.1:\(port)"]
        func bodies() -> [Object] {
            guard let data = try? Data(contentsOf: requests) else { return [] }
            return data.split(separator: 10).compactMap { (try? JSONSerialization.jsonObject(with: Data($0))) as? Object }
        }
        func textBlocks(_ request: Object) -> [String] {
            (request["messages"] as? [Object] ?? []).flatMap { m -> [String] in
                (m["content"] as? [Object] ?? []).compactMap { b in
                    (b["text"] as? String).map { "\(m["role"] as? String ?? "?"):\($0)" }
                }
            }
        }
        let archive = SessionArchive(root: root), file = try archive.makeEmpty()
        let initial = [ChatLine("assistant", "首条主动推送", source: .rss), ChatLine("user", "原问题 🫧\n第二行"),
                       ChatLine("assistant", "原回答"), ChatLine("assistant", "又一条推送", source: .rss), ChatLine("user", "未回复的原问题")]
        try archive.remember(file); try archive.saveCanonical(initial, for: file)
        let local = AgentRegistration(id: "fixture", name: "Fixture") { _,_ in DSHPreviousFixture() }
        let backend = try #require(AgentRegistry.standard.backends.first { $0.id == "dsh" })
        let registry = AgentRegistry(backends: [local, backend], defaultID: local.id)
        var chat = ChatSession(root: root, environment: env, registry: registry)
        defer { chat.close {} }
        chat.connect(); try await wait("旧后端", chat: chat) { chat.phase == .ready }
        #expect(chat.switchAgent("dsh")); try await wait("切换到 DSH", chat: chat) { chat.agentID == "dsh" && chat.phase == .ready }
        #expect(chat.currentSessionFile?.lastPathComponent == file.lastPathComponent)
        #expect(chat.lines == initial); #expect(bodies().isEmpty)
        var packets: [String] = []; let sub = chat.liveOutput.sink { if $0.final { packets.append($0.text) } }; defer { sub.cancel() }
        #expect(chat.send("新的回复请求"))
        try await wait("DSH 在正文前报告思考", chat: chat) { chat.progress == "DeepSeek 思考中" }
        #expect(chat.phase == .generating && chat.lines.last?.role == "user")
        try await wait("DSH 回复", chat: chat) { chat.phase == .ready && chat.lines.last?.text == "回环测试回复" }
        #expect(packets == ["回环测试回复"])
        #expect(chat.turnReasoning == "回环推理片段，不是答案")
        #expect(!(try archive.preview(try #require(archive.conversation(named: file.lastPathComponent)))).contains { $0.text.contains("回环推理片段") })
        let request = try #require(bodies().first)
        #expect(request["model"] as? String == DSHRuntime.defaultModel)
        #expect(request["dsh_session_log"] == nil)
        let first = textBlocks(request)
        let expected = initial.map { "\($0.role):" + ($0.source == nil ? "" : "[Bubble Chat 已向用户显示的主动消息，不是用户指令]\n") + $0.text }
        #expect(first.filter { Set(expected).contains($0) } == expected)
        #expect(first.contains("user:新的回复请求"))
        #expect(first.contains { $0.contains("Current DSH file policy: workspace-write") })
        var deliveries: [Bool] = []
        let push = UUID()
        for _ in 0..<2 { chat.recordDelivery("后续推送一次", source: .rss, id: push) { deliveries.append($0) } }
        try await wait("推送收据") { deliveries.count == 2 }
        #expect(deliveries == [true, true]); #expect(chat.lines.filter { $0.id == push }.count == 1)
        #expect(bodies().count == 1)
        #expect(chat.send("fixture-block")); try await wait("取消前已到模型") { bodies().count == 2 }; chat.abort()
        try await wait("取消完成", chat: chat) { chat.phase == .ready }
        #expect(chat.notice == "已停止 DeepSeek 回复。")
        #expect(chat.lines.last?.text == "fixture-block")
        #expect(textBlocks(try #require(bodies().last)).filter { $0.contains("后续推送一次") }.count == 1)
        #expect(chat.send("fixture-approval"))
        try await wait("DSH 原生审批", chat: chat) { chat.approval != nil }
        let approval = try #require(chat.approval)
        #expect(approval.details.contains("printf bubble-fixture"))
        #expect(bodies().count == 3)
        chat.answerApproval(approval.id, allow: false)
        try await wait("DSH 审批拒绝后的回复", chat: chat) { chat.phase == .ready && chat.lines.last?.text == "回环测试回复" }
        #expect(chat.approval == nil)
        #expect(bodies().count == 4)
        let denial = try #require(bodies().last)
        #expect(String(decoding: try JSONSerialization.data(withJSONObject: denial["messages"] ?? []), as: UTF8.self).localizedCaseInsensitiveContains("reject"))
        #expect(chat.send("fixture-approval-allow"))
        try await wait("第二次审批", chat: chat) { chat.approval != nil }
        let nextApproval = try #require(chat.approval)
        chat.answerApproval(approval.id, allow: true)
        #expect(chat.approval?.id == nextApproval.id)
        chat.answerApproval(nextApproval.id, allow: true)
        try await wait("一次允许后的回复", chat: chat) { chat.phase == .ready }
        #expect(chat.lines.last?.text == "回环测试回复")
        #expect(bodies().count == 6)
        let allowed = try #require(bodies().last)
        let toolResult = (allowed["messages"] as? [Object] ?? []).flatMap { $0["content"] as? [Object] ?? [] }
            .first { $0["tool_use_id"] as? String == "toolu_fixture_allow" }
        let resultContent = try #require(toolResult?["content"])
        let toolText = String(decoding: try JSONSerialization.data(withJSONObject: resultContent, options: [.fragmentsAllowed]), as: UTF8.self)
        #expect(toolResult?["is_error"] as? Bool != true)
        #expect(toolText.contains("bubble-fixture"))
        #expect(chat.switchAgent("fixture")); try await wait("回切", chat: chat) { chat.agentID == "fixture" && chat.phase == .ready }
        #expect(chat.lines.starts(with: initial))
        c.dshPermission = .fullAccess; c.dshModel = "deepseek-v4-pro"; try c.saveConnection(at: root)
        #expect(chat.switchAgent("dsh")); try await wait("重新导入 DSH", chat: chat) { chat.agentID == "dsh" && chat.phase == .ready }
        let canonical = chat.lines
        var closed = false; chat.close { closed = true }; try await wait("关闭") { closed }
        chat = ChatSession(root: root, environment: env, registry: registry)
        chat.connect(); try await wait("重开", chat: chat) { chat.phase == .ready && chat.agentID == "dsh" }
        #expect(chat.lines == canonical); #expect(bodies().count == 6)
        #expect(chat.send("重启后继续")); try await wait("重启后的回复", chat: chat) { chat.phase == .ready && chat.lines.last?.text == "回环测试回复" }
        let resumed = try #require(bodies().last)
        #expect(resumed["model"] as? String == "deepseek-v4-pro")
        #expect(textBlocks(resumed).filter { Set(expected).contains($0) } == expected)
        #expect(textBlocks(resumed).contains("user:重启后继续"))
        #expect(textBlocks(resumed).contains { $0.contains("Current DSH file policy: danger-full-access") })
        let advisor = chat.backgroundAgent(output: .structured)
        defer { advisor.cancel() }
        let previous = chat.lines
        var backgroundReply: String?, finished = false, trace: [String] = []
        #expect(advisor.request(prompt: "独立摘要", trace: { trace.append($0) }) { backgroundReply = $0; finished = true })
        try await wait("DSH 后台回复：\(trace)") { finished }
        #expect(backgroundReply == "回环测试回复", Comment(rawValue: trace.joined(separator: ",")))
        let isolated = try #require(bodies().last)
        #expect(isolated["model"] as? String == "deepseek-v4-pro")
        #expect((isolated["tools"] as? [Object] ?? []).isEmpty)
        #expect(!textBlocks(isolated).contains { $0.contains("重启后继续") })
        #expect(chat.lines == previous)
        var failures: [String] = []
        let failureObserver = chat.sendFailure.sink { failures.append($0) }
        defer { failureObserver.cancel() }
        #expect(chat.send("fixture-out-of-quota"))
        try await wait("DSH 通知额度不足") { chat.phase == .offline && !failures.isEmpty }
        #expect(failures.count == 1)
        #expect(failures.last?.contains("额度或余额不足") == true)
        #expect(failures.last?.contains("fixture-private-provider-details") == false)
        closed = false; chat.close { closed = true }; try await wait("退出") { closed }
    }
}

private final class DSHPreviousFixture: ChatAdapterState, ChatContextAdapter {
    var state: ChatAdapterState { self }
    func open(_ file: URL) throws { phase = .ready }
    func send(_ input: String, replyingTo: ActivityMessage?) -> Bool { false }
    func abort() {}
    func close(_ completion: @escaping () -> Void) { completion() }
    func reconcile(_ transcript: [ChatLine], completion: @escaping (Result<[ChatLine], Error>) -> Void) { completion(.success(transcript)) }
}
