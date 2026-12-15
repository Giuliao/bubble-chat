import Foundation
import Testing
@testable import ChatCore

@MainActor struct TraexIntegrationTests {
    @Test func catalogUsesExactRoutesAndIgnoresOtherProviders() throws {
        let catalog = try #require(DSHModelCatalog(["configOptions": [[
            "id": "model", "currentValue": "[\"deepseek-official\",\"same-id\"]", "options": [
                ["group": "deepseek-official", "options": [["value": "[\"deepseek-official\",\"same-id\"]", "name": "Official"]]],
                ["group": "traex", "options": [
                    ["value": "[\"traex\",\"same-id\"]", "name": "TraeX"],
                    ["value": "[\"traex\",\"same-id\"]", "name": "Duplicate"],
                    ["value": "[\"deepseek-official\",\"forged\"]", "name": "Wrong route"],
                    ["value": "invalid-route"]
                ]]
            ]
        ]]]))
        #expect(catalog.current == ["deepseek-official", "same-id"])
        #expect(catalog.choices(for: .traex) == [.init(id: "same-id", name: "TraeX")])
        #expect(catalog.choices(for: .official) == [.init(id: "same-id", name: "Official")])
        #expect(catalog.providers.map(\.id) == [.official, .traex])
    }

    private func wait(_ label: String, chat: ChatSession? = nil, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(30)
        while !condition() {
            guard Date() < deadline else { throw ChatFailure("\(label) 超时：\(chat?.notice ?? "无错误")") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BUBBLE_TEST_DSH"] != nil && ProcessInfo.processInfo.environment["BUBBLE_TEST_TRAEX"] != nil))
    func realPluginDiscoversSelectsAndRestoresContextWithoutWritingDesktopGrant() async throws {
        let env = ProcessInfo.processInfo.environment, fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString), root = temp.appendingPathComponent("app")
        let cli = try #require(env["BUBBLE_TEST_DSH"])
        let source = URL(fileURLWithPath: try #require(env["BUBBLE_TEST_TRAEX"])).resolvingSymlinksInPath()
        var config = try Configuration.prepare(at: root)
        defer { try? fm.removeItem(at: temp) }
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let server = Process(); server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = [project.appendingPathComponent("scripts/test-dsh-provider.py").path, temp.path]; try server.run()
        defer { if server.isRunning { server.terminate(); server.waitUntilExit() } }
        let portFile = temp.appendingPathComponent("port"), requests = temp.appendingPathComponent("traex-requests.jsonl")
        try await wait("loopback server") { fm.fileExists(atPath: portFile.path) }
        let port = try #require(Int(String(contentsOf: portFile, encoding: .utf8)))
        let desktop = temp.appendingPathComponent(".dsh/profiles/desktop/node_modules/@bytedance-dev")
        try DSHRuntime.makePrivate(desktop)
        let plugin = desktop.appendingPathComponent("dsh-provider-traex")
        try fm.copyItem(at: source, to: plugin)
        // Only the temporary fixture redirects fetch. Refuse all non-loopback traffic from the plugin.
        let entry = plugin.appendingPathComponent("lib/index.js")
        let shim = """
        const fixtureFetch = globalThis.fetch;
        globalThis.fetch = (input, options) => {
          const url = new URL(input);
          if (url.origin !== 'https://copilot-cn.bytedance.net') throw new Error('unexpected test host');
          return fixtureFetch('http://127.0.0.1:\(port)' + url.pathname, options);
        };

        """
        try (shim + String(contentsOf: entry, encoding: .utf8)).write(to: entry, atomically: true, encoding: .utf8)
        let store = temp.appendingPathComponent(".dsh/.credentials.yaml")
        func grant(expires: Date) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["version": 1, "refs": ["DEEPSEEK_API_KEY": "must-not-be-used"],
                "records": ["provider-traex/oauth": ["kind": "grant", "payload": ["version": 1, "access": "fixture-traex",
                    "expires": Int(expires.timeIntervalSince1970 * 1000), "refresh": "fixture-refresh",
                    "ssoAccess": "fixture-sso", "ssoExpires": Int(expires.timeIntervalSince1970 * 1000)]]]])
        }
        let fixture = try grant(expires: Date().addingTimeInterval(3600))
        #expect(fm.createFile(atPath: store.path, contents: fixture, attributes: [.posixPermissions: 0o600]))
        try DSHRuntime.saveKey("unrelated-app-key", at: root)
        let archive = SessionArchive(root: root), file = try archive.makeEmpty()
        let transcript = [ChatLine("user", "旧问题"), ChatLine("assistant", "旧回复"), ChatLine("assistant", "旧 RSS", source: .rss)]
        try archive.remember(file); try archive.saveCanonical(transcript, for: file)
        let cliEnv = ["HOME": temp.path, "TMPDIR": temp.path, "TRAEX_CODEBASE_JWT": "wrong-inherited-key"]
        let chat = ChatSession(root: root, environment: cliEnv)
        defer { chat.close {} }
        var catalog: Result<[DSHModelOption], Error>?
        let cancel = try chat.discoverTraexModels(dshPath: cli) { catalog = $0 }
        defer { cancel() }
        try await wait("TraeX catalog") { catalog != nil }
        #expect(try #require(catalog).get() == [.init(id: "fixture-traex-model", name: "TraeX Test")])
        #expect(!fm.fileExists(atPath: requests.path))
        #expect(try archive.canonicalTranscript(for: file) == transcript)

        config.dshPath = cli; config.dshProvider = .traex; config.dshTraexModel = "fixture-traex-model"
        try config.saveConnection(at: root)
        #expect(chat.switchAgent("dsh"))
        try await wait("TraeX connect", chat: chat) { chat.phase == .ready || chat.notice != nil }
        #expect(chat.phase == .ready)
        #expect(chat.agentName == "TraeX" && chat.currentSessionFile == file && chat.lines == transcript)
        #expect(chat.send("新问题"))
        try await wait("TraeX reply", chat: chat) { chat.lines.last?.agentDisplayName == "TraeX" || chat.notice != nil }
        try await wait("TraeX finish", chat: chat) { chat.phase == .ready || chat.notice != nil }
        #expect(chat.lines.last?.text == "TraeX 回环回复")
        let request = try #require(String(contentsOf: requests, encoding: .utf8).split(separator: "\n").first)
        #expect(request.contains("旧问题") && request.contains("旧回复") && request.contains("旧 RSS") && request.contains("新问题"))
        #expect(try Data(contentsOf: store) == fixture)

        config.dshTraexModel = "nonexistent-model"; try config.saveConnection(at: root)
        chat.applyConnectionChanges(for: ["dsh"])
        try await wait("reject unavailable route", chat: chat) { chat.notice?.contains("仍在使用TraeX") == true }
        #expect(chat.canUseConnectedRoute)
        let background = chat.backgroundAgent(timeout: 25, output: .structured)
        defer { background.cancel() }
        var backgroundReply: String?, finished = false
        #expect(background.request(prompt: "隔离摘要") { backgroundReply = $0; finished = true })
        try await wait("background on committed route", chat: chat) { finished }
        #expect(backgroundReply == "TraeX 回环回复")
        let isolated = try #require(String(contentsOf: requests, encoding: .utf8).split(separator: "\n").last)
        let wire = try #require(JSONSerialization.jsonObject(with: Data(isolated.utf8)) as? Object)
        #expect(wire["config_name"] as? String == "fixture-traex-model")
        #expect((wire["tools"] as? [Object] ?? []).isEmpty)
        #expect(isolated.contains("隔离摘要") && !isolated.contains("旧问题") && !isolated.contains("新问题"))

        let expired = try grant(expires: Date().addingTimeInterval(-60))
        try expired.write(to: store)
        var unavailable: Result<[DSHModelOption], Error>?
        let stop = try chat.discoverTraexModels(dshPath: cli) { unavailable = $0 }
        defer { stop() }
        try await wait("expired grant rejected") { unavailable != nil }
        #expect(throws: ChatFailure.self) { try #require(unavailable).get() }
        #expect(try Data(contentsOf: store) == expired)
        var closed = false; chat.close { closed = true }; try await wait("close") { closed }
    }
}
