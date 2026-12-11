import Foundation
import Testing
@testable import ChatCore

@MainActor struct CodexSetupTests {
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        _ = try Configuration.prepare(at: root)
        return root
    }

    @Test func setupPreservesUnrelatedConfigurationAndExistingLogin() throws {
        let fs = FileManager.default, root = try temporaryRoot()
        defer { try? fs.removeItem(at: root) }
        let normal = root.appendingPathComponent("normal-codex", isDirectory: true)
        try fs.createDirectory(at: normal, withIntermediateDirectories: false)
        let normalConfig = normal.appendingPathComponent("config.toml")
        let original = Data("[mcp_servers.example]\nenabled = true\n".utf8)
        try original.write(to: normalConfig)
        let file = root.appendingPathComponent("app.json")
        try JSONSerialization.data(withJSONObject: ["codexPath": "/usr/bin/true", "codexHome": normal.path,
            "codexModel": "fixture", "model": "pi/fixture", "unrelated": ["keep": true]]).write(to: file)
        let environment = ["HOME": root.path, "CODEX_HOME": normal.path]
        try CodexSetup.prepare(at: root, environment: environment)
        let profile = CodexSetup.directory(at: root)
        let config = try Configuration.prepare(at: root)
        #expect(config.codexHome == profile.path && config.codexModel == "fixture" && config.model == "pi/fixture")
        let savedData = try Data(contentsOf: file)
        let saved = try JSONSerialization.jsonObject(with: savedData) as? [String: Any]
        #expect(saved?["unrelated"] as? [String: Bool] == ["keep": true])
        let mockAuth = Data("{\"fixture\":true}".utf8)
        let auth = profile.appendingPathComponent("auth.json")
        try mockAuth.write(to: auth)
        try CodexSetup.prepare(at: root, environment: environment)
        #expect(try Data(contentsOf: auth) == mockAuth)
        #expect(try Data(contentsOf: normalConfig) == original)
        #expect(try Data(contentsOf: file) == savedData)
        #expect(!fs.fileExists(atPath: normal.appendingPathComponent("auth.json").path))
    }

    @Test func setupRefusesSymlinksAndDoesNotOverwriteCustomSettings() throws {
        let fs = FileManager.default, root = try temporaryRoot()
        defer { try? fs.removeItem(at: root) }
        var config = try Configuration.prepare(at: root)
        config.codexPath = "/usr/bin/true"
        try config.saveConnection(at: root)
        let home = CodexSetup.directory(at: root), existing = root.appendingPathComponent("workspace")
        try fs.createSymbolicLink(at: home, withDestinationURL: existing)
        #expect(throws: ChatFailure.self) { try CodexSetup.prepare(at: root) }
        #expect(!fs.fileExists(atPath: existing.appendingPathComponent("config.toml").path))
        try fs.removeItem(at: home)
        try fs.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let settings = home.appendingPathComponent("config.toml"), original = Data("# custom configuration\n".utf8)
        try original.write(to: settings)
        #expect(throws: ChatFailure.self) { try CodexSetup.prepare(at: root) }
        #expect(try Data(contentsOf: settings) == original)
        #expect(try Configuration.prepare(at: root).codexHome == nil)
        try fs.removeItem(at: settings)
        try CodexSetup.prepare(at: root)
        try fs.createSymbolicLink(at: home.appendingPathComponent("auth.json"), withDestinationURL: existing.appendingPathComponent("external-auth"))
        #expect(throws: ChatFailure.self) { try CodexSetup.prepare(at: root) }
        #expect(throws: ChatFailure.self) { try CodexLoginProcess().start(.login, at: root) { _ in } }
    }

    @Test func loginUsesOnlyTheDedicatedDirectoryAndRechecksState() async throws {
        let fs = FileManager.default, root = try temporaryRoot()
        defer { try? fs.removeItem(at: root) }
        let cli = root.appendingPathComponent("fixture-codex")
        // No browser or model: simulate the CLI writing its own profile and returning status.
        try Data(#"""
        #!/bin/sh
        expected=$(cd "$CODEX_HOME" && pwd -P) || exit 2
        [ "$1" = login ] && [ "$(pwd -P)" = "$expected" ] || exit 2
        [ -z "${CODEX_API_KEY+x}${OPENAI_API_KEY+x}${CODEX_ACCESS_TOKEN+x}" ] || exit 3
        if [ "$2" = status ]; then
          [ "$3" = '-c' ] && [ "$4" = 'cli_auth_credentials_store = "file"' ] || exit 4
          [ -e "$CODEX_HOME/auth.json" ]; exit $?
        fi
        [ "$2" = '-c' ] && [ "$3" = 'cli_auth_credentials_store = "file"' ] || exit 5
        printf '%s' '{}' > "$CODEX_HOME/auth.json"
        """#.utf8).write(to: cli)
        try fs.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        var config = try Configuration.prepare(at: root)
        config.codexPath = cli.path
        try config.saveConnection(at: root)
        let inherited = root.appendingPathComponent("workspace").path
        let env = ["HOME": root.path, "CODEX_HOME": inherited, "CODEX_API_KEY": "fixture", "OPENAI_API_KEY": "fixture", "CODEX_ACCESS_TOKEN": "fixture"]
        let login = CodexLoginProcess()
        #expect(throws: ChatFailure.self) { try login.start(.login, at: root, environment: env) { _ in } }
        try CodexSetup.prepare(at: root, environment: env)
        let before = try await run(.status, login: login, root: root, environment: env)
        #expect(before == .exited(1))
        let authorized = try await run(.login, login: login, root: root, environment: env)
        #expect(authorized == .exited(0))
        let after = try await run(.status, login: login, root: root, environment: env)
        #expect(after == .exited(0))
        #expect(!fs.fileExists(atPath: inherited + "/auth.json"))
        #expect(!fs.fileExists(atPath: root.appendingPathComponent("agent-selection.json").path))
    }

    @Test func cancelStopsTheLoginChildAndReportsCancellation() async throws {
        let fs = FileManager.default, root = try temporaryRoot()
        defer { try? fs.removeItem(at: root) }
        var config = try Configuration.prepare(at: root)
        let cli = root.appendingPathComponent("fixture-codex")
        try Data("#!/bin/sh\nexec /bin/sleep 60\n".utf8).write(to: cli)
        try fs.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        config.codexPath = cli.path
        try config.saveConnection(at: root)
        try CodexSetup.prepare(at: root)
        let login = CodexLoginProcess()
        var outcome: CodexLoginProcess.Outcome?
        try login.start(.login, at: root) { outcome = $0 }
        #expect(throws: ChatFailure.self) { try login.start(.login, at: root) { _ in } }
        try await Task.sleep(for: .milliseconds(30))
        login.cancel()
        let clock = ContinuousClock(), deadline = clock.now + .seconds(4)
        while outcome == nil && clock.now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        #expect(outcome == .cancelled)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["BUBLE_TEST_CODEX"] != nil))
    func realCLIStatusDoesNotUseTheTerminalLogin() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        var config = try Configuration.prepare(at: root)
        config.codexPath = ProcessInfo.processInfo.environment["BUBLE_TEST_CODEX"]
        try config.saveConnection(at: root)
        let env = ["HOME": root.path, "PATH": "/usr/bin:/bin"]
        try CodexSetup.prepare(at: root, environment: env)
        let outcome = try await run(.status, login: CodexLoginProcess(), root: root, environment: env)
        #expect(outcome == .exited(1))
        #expect(!FileManager.default.fileExists(atPath: CodexSetup.directory(at: root).appendingPathComponent("auth.json").path))
    }

    private func run(_ command: CodexLoginProcess.Command, login: CodexLoginProcess, root: URL,
                     environment: [String: String]) async throws -> CodexLoginProcess.Outcome {
        try await withCheckedThrowingContinuation { continuation in
            do { try login.start(command, at: root, environment: environment) { continuation.resume(returning: $0) } }
            catch { continuation.resume(throwing: error) }
        }
    }
}
