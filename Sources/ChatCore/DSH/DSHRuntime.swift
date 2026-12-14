import Foundation

public enum DSHRuntime {
    public static let version = "0.2.2-rc.5"
    public static let defaultModel = "deepseek-flash"
    private static let modes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
    static func home(_ root: URL) -> URL { root.appendingPathComponent("dsh-profile", isDirectory: true) }
    public static func executable(at root: URL) -> URL {
        root.appendingPathComponent("dsh-runtime/\(version)/node_modules/.bin/dsh")
    }
    public static func installed(at root: URL) -> Bool { FileManager.default.isExecutableFile(atPath: executable(at: root).path) }
    private static func credentials(_ root: URL) -> URL { home(root).appendingPathComponent("buble-credentials.json") }
    public static func hasSavedKey(at root: URL) -> Bool { FileManager.default.fileExists(atPath: credentials(root).path) }

    /// This document belongs to Buble only. JSON is a subset of the DSH credential store's YAML format.
    public static func saveKey(_ key: String, at root: URL) throws {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 1024, value.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else {
            throw ChatFailure("请输入有效的 DeepSeek API Key。")
        }
        try makePrivate(home(root))
        let temp = home(root).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let bytes = try JSONSerialization.data(withJSONObject: ["version": 1, "refs": ["DEEPSEEK_API_KEY": value]])
        guard FileManager.default.createFile(atPath: temp.path, contents: bytes, attributes: [.posixPermissions: 0o600]) else {
            throw ChatFailure("无法保存 DeepSeek 凭据。")
        }
        // Atomic without giving the replacement an interim default file mode.
        guard rename(temp.path, credentials(root).path) == 0 else { throw ChatFailure("无法更新 DeepSeek 凭据。") }
    }
    public static func removeKey(at root: URL) throws {
        if hasSavedKey(at: root) { try FileManager.default.removeItem(at: credentials(root)) }
    }

    static func makePrivate(_ directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: modes)
        let attrs = try fm.attributesOfItem(atPath: directory.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              let permissions = attrs[.posixPermissions] as? NSNumber, permissions.intValue & 0o077 == 0 else {
            throw ChatFailure("DSH 专用目录必须为当前用户私有目录。")
        }
    }

    static func path(_ env: [String: String]) -> String {
        // GUI apps may inherit an older Node first; prefer macOS package-manager paths.
        ["/opt/homebrew/bin", "/usr/local/bin", env["PATH"], "/usr/bin:/bin"].compactMap { $0 }.joined(separator: ":")
    }

    public static func install(at root: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try installSync(at: root) }
            DispatchQueue.main.async { completion(result) }
        }
    }
    private static func installSync(at root: URL) throws {
        if installed(at: root) { return }
        let fm = FileManager.default
        let runtime = executable(at: root).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let parent = runtime.deletingLastPathComponent()
        try makePrivate(parent)
        let staging = parent.appendingPathComponent(".install-" + UUID().uuidString)
        try makePrivate(staging); defer { try? fm.removeItem(at: staging) }
        var env = ["HOME": fm.homeDirectoryForCurrentUser.path, "PATH": path(ProcessInfo.processInfo.environment), "TMPDIR": NSTemporaryDirectory()]
        env["npm_config_userconfig"] = "/dev/null"; env["npm_config_globalconfig"] = "/dev/null"
        env["npm_config_cache"] = staging.appendingPathComponent("cache").path
        try run("node", ["-e", "const [a,b]=process.versions.node.split('.').map(Number);process.exit(a>24||a===24&&b>=9?0:1)"], cwd: staging, env: env,
                failure: "安装 DSH 需要 Node.js 24.9 或更新版本，并能从 PATH 找到 node。")
        try run("npm", ["install", "--prefix", staging.path, "--registry", "https://registry.npmjs.org", "--ignore-scripts", "--no-audit", "--no-fund", "--save-exact", "@deepseek-ai/dsh@\(version)"],
                cwd: staging, env: env, failure: "无法安装官方 DSH，请检查 npm 和网络后重试。")
        let manifest = staging.appendingPathComponent("node_modules/@deepseek-ai/dsh/package.json")
        let package = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? Object
        guard package?["name"] as? String == "@deepseek-ai/dsh", package?["version"] as? String == version,
              fm.isExecutableFile(atPath: staging.appendingPathComponent("node_modules/.bin/dsh").path) else {
            throw ChatFailure("无法验证安装的 DSH 版本。")
        }
        let payload = staging.appendingPathComponent("runtime", isDirectory: true)
        try makePrivate(payload)
        try fm.moveItem(at: staging.appendingPathComponent("node_modules"), to: payload.appendingPathComponent("node_modules"))
        do { try fm.moveItem(at: payload, to: runtime) }
        catch { if !installed(at: root) { throw error } }
    }
    private static func run(_ command: String, _ arguments: [String], cwd: URL, env: [String: String], failure: String) throws {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + arguments; process.environment = env; process.currentDirectoryURL = cwd
        process.standardInput = FileHandle.nullDevice; process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw ChatFailure(failure) }
        let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 180, execute: timer)
        process.waitUntilExit(); timer.cancel()
        guard process.terminationStatus == 0 else { throw ChatFailure(failure) }
    }

    static func launch(root: URL, config: Configuration, environment: [String: String], mailbox: URL) throws -> Process {
        let fm = FileManager.default
        let executable = config.dshPath.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? executable(at: root)
        guard fm.isExecutableFile(atPath: executable.path) else { throw ChatFailure("请先在设置里安装专用 DSH，或指定已安装的兼容版本。") }
        guard let bridge = Bundle.main.url(forResource: "buble-dsh", withExtension: "mjs")
            ?? Bundle.module.url(forResource: "buble-dsh", withExtension: "mjs") else { throw ChatFailure("应用缺少 DSH 桥接资源。") }
        try makePrivate(home(root))
        let cwd = root.appendingPathComponent("dsh-workspace", isDirectory: true)
        try makePrivate(cwd)
        let hasKey = hasSavedKey(at: root)
        let customEndpoint = !hasKey && !(environment["DEEPSEEK_BASE_URL"] ?? "").isEmpty
        // An ambient endpoint must not read app credentials, even if a key is saved later.
        let credentialFile = customEndpoint ? mailbox.appendingPathComponent("ambient-credentials.json") : credentials(root)
        // Do not share native logs across candidates. The complete canonical transcript is the recovery source.
        let patch: [Object] = [
            ["id": "credentials", "config": ["path": credentialFile.path]],
            ["id": "session-persistence-jsonl", "config": ["root": mailbox.appendingPathComponent("native").path]],
            ["id": "session-log-deepseek", "config": ["enabled": false]],
            ["id": "session-telemetry-otel", "disabled": true],
            ["id": "compaction-basic", "config": ["auto": false]],
            ["id": "acp", "config": ["provider": "deepseek-official", "model": config.dshModel ?? defaultModel]],
            ["insert": [["id": "buble-dsh", "name": bridge.path, "config": ["directory": mailbox.path]]]]
        ]
        let patchURL = mailbox.appendingPathComponent("overlay.yml")
        try JSONSerialization.data(withJSONObject: patch).write(to: patchURL, options: .withoutOverwriting)
        var env = environment.filter { !$0.key.hasPrefix("DSH_") && !$0.key.hasPrefix("NODE_") }
        env["PATH"] = path(environment)
        env["DSH_HOME"] = home(root).path
        // Never route a key explicitly stored in the app to an inherited custom endpoint.
        if hasKey { env["DEEPSEEK_BASE_URL"] = "https://api.deepseek.com/anthropic" }
        let p = Process(); p.executableURL = executable; p.environment = env
        p.currentDirectoryURL = cwd.resolvingSymlinksInPath()
        p.arguments = ["--profile", "acp", "--patch", patchURL.path]
        return p
    }
}
