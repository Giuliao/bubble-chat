import Foundation
import Testing
@testable import ChatCore

@MainActor struct MCodeIntegrationTests {
    private func wait(_ label: String, chat: ChatSession? = nil, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(30)
        while !condition() {
            guard Date() < deadline else { throw ChatFailure("\(label): \(chat?.notice ?? "超时")") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @Test func automaticSelectionKeepsInstalledChoiceAndSkipsMissingSavedCLI() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var config = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        config.piPath = "/nonexistent/pi"
        config.codexPath = "/nonexistent/codex"
        config.dshPath = "/usr/bin/true"
        config.mcodePath = "/usr/bin/true"
        let selection = root.appendingPathComponent("agent-selection.json")
        try config.saveConnection(at: root)
        try JSONEncoder().encode("pi").write(to: selection)
        let env = ["HOME": root.path, "PATH": "/usr/bin:/bin"]
        let auto = ChatSession(root: root, environment: env)
        #expect(auto.agentID == "dsh")
        #expect(!auto.isAgentInstalled("pi"))
        try JSONEncoder().encode("mcode").write(to: selection)
        #expect(ChatSession(root: root, environment: env).agentID == "mcode")
        config.dshPath = "/nonexistent/dsh"; config.mcodePath = "/nonexistent/mcode"
        try config.saveConnection(at: root)
        let missing = ChatSession(root: root, environment: env)
        missing.connect()
        #expect(missing.agentID.isEmpty && missing.notice?.contains("未检测到") == true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BUBBLE_TEST_MCODE"] != nil))
    func realMCodeReusesCLIConfigurationAndSendsCurrentContextOnce() async throws {
        let exe = try #require(ProcessInfo.processInfo.environment["BUBBLE_TEST_MCODE"])
        let fm = FileManager.default, temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = temp.appendingPathComponent("app"), profile = temp.appendingPathComponent("mcode")
        var config = try Configuration.prepare(at: root)
        defer { try? fm.removeItem(at: temp) }
        config.mcodePath = exe; config.mcodePermission = .approval
        try config.saveConnection(at: root)
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let server = Process(); server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = [project.appendingPathComponent("scripts/test-dsh-provider.py").path, temp.path]; try server.run()
        defer { if server.isRunning { server.terminate(); server.waitUntilExit() } }
        let portFile = temp.appendingPathComponent("port"), requests = temp.appendingPathComponent("requests.jsonl")
        try await wait("fixture port") { fm.fileExists(atPath: portFile.path) }
        let port = try #require(Int(String(contentsOf: portFile, encoding: .utf8)))
        let env = ["HOME": temp.path, "TMPDIR": temp.path, "MINIMAX_DATA_DIR": profile.path,
                   "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "MCODE_PROVIDER_API_KEY": "fixture-mcode-token"]
        let setup = Process(); setup.executableURL = URL(fileURLWithPath: exe); setup.currentDirectoryURL = temp; setup.environment = env
        setup.arguments = ["provider", "add", "--name", "Bubble Fixture", "--base-url", "http://127.0.0.1:\(port)",
                           "--api-format", "anthropic-messages", "--model", "fixture", "--use"]
        setup.standardOutput = FileHandle.nullDevice; setup.standardError = FileHandle.nullDevice
        try setup.run()
        defer { if setup.isRunning { setup.terminate() } }
        try await wait("fixture config") { !setup.isRunning }
        try #require(setup.terminationStatus == 0)
        let configFile = profile.appendingPathComponent("config.yaml")
        let original = try Data(contentsOf: configFile)
        let archive = SessionArchive(root: root), file = try archive.makeEmpty()
        let history = [ChatLine("user", "旧问题"), ChatLine("assistant", "旧回答"), ChatLine("assistant", "旧推送", source: .rss)]
        try archive.remember(file); try archive.saveCanonical(history, for: file)
        let chat = ChatSession(root: root, environment: env)
        defer { chat.close {} }
        #expect(chat.switchAgent("mcode"))
        try await wait("MCode connect", chat: chat) { chat.phase == .ready || chat.notice != nil }
        try #require(chat.phase == .ready, Comment(rawValue: chat.notice ?? "OFFLINE"))
        #expect(chat.currentSessionFile == file && chat.lines == history)
        #expect(chat.send("新问题"))
        try await wait("MCode reply", chat: chat) { chat.phase == .ready || chat.notice != nil }
        #expect(chat.lines.last?.text == "回环测试回复", Comment(rawValue: chat.notice ?? ""))
        let payload = try #require(String(contentsOf: requests, encoding: .utf8).split(separator: "\n").last)
        #expect(payload.contains("旧问题") && payload.contains("旧回答") && payload.contains("旧推送") && payload.contains("新问题"))
        #expect(chat.send("再问一句"))
        try await wait("MCode second reply", chat: chat) { chat.phase == .ready || chat.notice != nil }
        #expect(chat.notice == nil, Comment(rawValue: chat.notice ?? ""))
        let sent = try String(contentsOf: requests, encoding: .utf8).split(separator: "\n")
        let next = try #require(sent.last(where: { $0.contains("再问一句") }), Comment(rawValue: "logged requests: \(sent.count)"))
        #expect(next.components(separatedBy: "旧问题").count == 2)
        // The CLI owns housekeeping in its profile. Verify that ACP did not change the explicit connection settings.
        let updated = try String(contentsOf: configFile, encoding: .utf8)
        for line in String(decoding: original, as: UTF8.self).split(separator: "\n") where line.hasPrefix("defaultModel:") || line.hasPrefix("permissionMode:") {
            #expect(updated.contains(line))
        }
        var closed = false; chat.close { closed = true }; try await wait("MCode close") { closed }
    }
}
