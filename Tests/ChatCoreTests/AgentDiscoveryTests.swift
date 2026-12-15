import Foundation
import Testing
@testable import ChatCore

@MainActor struct AgentDiscoveryTests {
    private func fixture(_ body: (URL) async throws -> Void) async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        try await body(home)
    }

    private func executable(_ path: URL, _ script: String = "#!/bin/sh\nexit 0\n") throws {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(script.utf8).write(to: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
    }

    @Test func mcodeInstallerDirectoryDoesNotRequireLoginShell() async throws {
        try await fixture { home in
            let env = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            let installed = home.appendingPathComponent(".minimax-code/bin/mcode")
            try executable(installed)
            #expect(AgentExecutable.locate("mcode", override: nil, environment: env) == installed)
            #expect(AgentExecutable.locate("mcode", override: "/nonexistent/mcode", environment: env) == nil)
        }
    }

    @Test func shellFindsOnlyRequestedExecutableFilesAndDoesNotRunThem() async throws {
        try await fixture { home in
            let bin = home.appendingPathComponent("custom tools"), path = bin.appendingPathComponent("bubble-test-mcode")
            try executable(path, "#!/bin/sh\ntouch \"$HOME/unexpected-execution\"\n")
            let zshrc = """
            printf 'unrelated terminal startup message\\n'
            export PATH="$HOME/custom tools:$PATH"
            export BUBBLE_TEST_NOT_IMPORTED='shell-only'
            alias bubble-test-alias='\(path.path)'
            bubble-test-function() { :; }
            """
            try Data(zshrc.utf8).write(to: home.appendingPathComponent(".zshrc"))
            let env = ["HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin"]
            let found = LoginShellDiscovery.discover([path.lastPathComponent, "bubble-test-alias", "bubble-test-function", "; touch x"], environment: env, shell: URL(fileURLWithPath: "/bin/zsh"))
            #expect(found.mapValues(\.path) == [path.lastPathComponent: path.path])
            #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("unexpected-execution").path))
        }
    }

    @Test func cachedShellPathIsUsedForLaunchUntilRefreshOrExplicitOverride() async throws {
        try await fixture { home in
            let root = home.appendingPathComponent("config"), name = "bubble-fixture-agent"
            var config = try Configuration.prepare(at: root)
            let path = home.appendingPathComponent("custom tools/\(name)")
            try executable(path)
            let env = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            var local = AgentRegistration(id: name, name: "Fixture CLI") { _, environment in
                guard AgentExecutable.locate(name, override: nil, environment: environment) == path else {
                    throw ChatFailure("Fixture CLI path not passed to adapter")
                }
                return DiscoveryFixtureAdapter()
            }
            local.configuredPath = { $0?.mcodePath }
            let fallback = AgentRegistration(id: "fixture", name: "Fallback") { _, _ in DiscoveryFixtureAdapter() }
            let chat = ChatSession(root: root, environment: env, registry: .init(backends: [local, fallback], defaultID: fallback.id))
            defer { chat.close {} }
            try JSONEncoder().encode(name).write(to: root.appendingPathComponent("agent-selection.json"))

            chat.refreshAgentDiscovery { names, _ in names == [name] ? [name: path] : [:] }
            chat.connect()
            try await waitUntil { chat.phase == .ready }
            #expect(chat.agentID == name && chat.isAgentInstalled(name))
            #expect(chat.agentLaunchEnvironment(for: name)["PATH"]?.hasPrefix(path.deletingLastPathComponent().path + ":") == true)
            #expect(chat.agentLaunchEnvironment(for: fallback.id) == env)

            config.mcodePath = "/nonexistent/\(name)"
            try config.saveConnection(at: root)
            #expect(!chat.isAgentInstalled(name))
            #expect(chat.agentLaunchEnvironment(for: name) == env)
            config.mcodePath = nil
            try config.saveConnection(at: root)
            chat.refreshAgentDiscovery { _, _ in [:] }
            try await waitUntil { !chat.isDetectingAgents }
            #expect(!chat.isAgentInstalled(name))
            #expect(chat.agentID == name && chat.phase == .ready)
        }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while !condition() {
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw ChatFailure("Discovery did not settle") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    @Test func shellTimeoutDoesNotWaitForStartupToFinish() async throws {
        try await fixture { home in
            try Data("/bin/sleep 3\n".utf8).write(to: home.appendingPathComponent(".zshrc"))
            let start = ProcessInfo.processInfo.systemUptime
            let found = LoginShellDiscovery.discover(["mcode"], environment: ["HOME": home.path, "ZDOTDIR": home.path, "PATH": "/usr/bin:/bin"],
                                                     shell: URL(fileURLWithPath: "/bin/zsh"), timeout: 0.2)
            #expect(found.isEmpty)
            #expect(ProcessInfo.processInfo.systemUptime - start < 2)
        }
    }
}

private final class DiscoveryFixtureAdapter: ChatAdapterState, ChatContextAdapter {
    var state: ChatAdapterState { self }
    func open(_ file: URL) throws { phase = .ready }
    func send(_ input: String, replyingTo message: ActivityMessage?) -> Bool { false }
    func abort() {}
    func close(_ completion: @escaping () -> Void) { completion() }
    func reconcile(_ transcript: [ChatLine], completion: @escaping (Result<[ChatLine], Error>) -> Void) {
        completion(.success(transcript))
    }
}