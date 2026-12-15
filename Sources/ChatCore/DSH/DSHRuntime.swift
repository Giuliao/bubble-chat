import Foundation

public enum DSHRuntime {
    public static let defaultModel = "deepseek-flash"
    private static let modes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
    static func home(_ root: URL) -> URL { root.appendingPathComponent("dsh-profile", isDirectory: true) }
    private static func credentials(_ root: URL) -> URL { home(root).appendingPathComponent("bubble-credentials.json") }
    public static func hasSavedKey(at root: URL) -> Bool { FileManager.default.fileExists(atPath: credentials(root).path) }

    /// This document belongs to Bubble only. JSON is a subset of the DSH credential store's YAML format.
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

    /// A configured path is authoritative; a broken override is never silently ignored.
    static func resolveExecutable(_ override: String?, environment: [String: String], homeDirectory: URL,
                                  fallbackDirectories: [String] = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]) throws -> URL {
        func executable(_ path: String) -> Bool {
            var isDirectory: ObjCBool = false
            let fm = FileManager.default
            return path.hasPrefix("/") && fm.fileExists(atPath: path, isDirectory: &isDirectory)
                && !isDirectory.boolValue && fm.isExecutableFile(atPath: path)
        }
        if let override, !override.isEmpty {
            let value = (override as NSString).expandingTildeInPath
            guard executable(value) else { throw ChatFailure("DSH 路径不可执行：\(override)。请在「Agent 连接」更正路径或留空自动查找。") }
            return URL(fileURLWithPath: value)
        }
        let directories = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + [homeDirectory.appendingPathComponent(".local/bin").path] + fallbackDirectories
        if let match = directories.lazy.filter({ $0.hasPrefix("/") })
            .map({ URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("dsh") })
            .first(where: { executable($0.path) }) { return match }
        throw ChatFailure("未找到系统已安装的 dsh。请检查终端的 dsh，或在「Agent 连接」指定其绝对路径。")
    }

    static func launch(root: URL, config: Configuration, environment: [String: String], mailbox: URL,
                       background: Bool = false, catalog: Bool = false) throws -> Process {
        let homeDirectory = environment["HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
            ?? FileManager.default.homeDirectoryForCurrentUser
        guard let executable = AgentExecutable.locate("dsh", override: config.dshPath, environment: environment) else {
            throw ChatFailure("未找到可执行的 dsh。请在「Agent 连接」检查路径或安装情况。")
        }
        guard let bridge = Bundle.main.url(forResource: "bubble-dsh", withExtension: "mjs")
            ?? Bundle.module.url(forResource: "bubble-dsh", withExtension: "mjs") else { throw ChatFailure("应用缺少 DSH 桥接资源。") }
        try makePrivate(home(root))
        let cwd = (background || catalog) ? mailbox.appendingPathComponent("workspace", isDirectory: true) : root.appendingPathComponent("dsh-workspace", isDirectory: true)
        try makePrivate(cwd)
        let provider = config.dshProvider ?? .official
        let model = config.selectedDSHModel
        if !catalog && model == nil { throw ChatFailure("请在「Agent 连接」选择一个 DSH 模型。") }
        let hasKey = provider == .official && hasSavedKey(at: root)
        let customEndpoint = !hasKey && ["DEEPSEEK_BASE_URL", "DEEPSEEK_SEARCH_BASE_URL"].contains { !(environment[$0] ?? "").isEmpty }
        let terminalHome = environment["DSH_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
            ?? homeDirectory.appendingPathComponent(".dsh", isDirectory: true)
        let store = terminalHome.appendingPathComponent(".credentials.yaml").path
        let cliEntry = executable.resolvingSymlinksInPath().path
        let credentialFile = (customEndpoint || provider != .official || catalog)
            ? mailbox.appendingPathComponent("ambient-credentials.json") : credentials(root)
        var bridgeConfig: Object = ["directory": mailbox.path, "background": background || catalog]
        let package = terminalHome.appendingPathComponent("profiles/desktop/node_modules/@bytedance-dev/dsh-provider-traex", isDirectory: true)
        let hasTraex = FileManager.default.fileExists(atPath: package.appendingPathComponent("package.json").path)
        if provider == .traex && !catalog && !hasTraex {
            throw ChatFailure("未找到 DSH Desktop 的 TraeX 插件。请在 Desktop 中启用 TraeX，再刷新提供方。")
        }
        if catalog || provider == .traex {
            bridgeConfig["announceReady"] = true
            bridgeConfig["optionalTraex"] = catalog
            if hasTraex {
                bridgeConfig["traexPackage"] = package.resolvingSymlinksInPath().path
                bridgeConfig["traexCredentials"] = store
                bridgeConfig["cliEntry"] = cliEntry
            }
        }
        if provider == .official && !hasKey && !customEndpoint && !catalog {
            bridgeConfig["terminalCredentials"] = store
            bridgeConfig["cliEntry"] = cliEntry
        }
        // Do not share native logs across candidates. The complete canonical transcript is the recovery source.
        let officialOnly = provider == .traex || hasKey || bridgeConfig["terminalCredentials"] != nil
        let initialRoute: Object = catalog ? ["provider": DSHProvider.official.rawValue, "model": defaultModel]
            : ["provider": provider.rawValue, "model": model ?? defaultModel]
        var patch: [Object] = [
            ["id": "credentials", "config": ["path": credentialFile.path]],
            ["id": "session-persistence-jsonl", "config": ["root": mailbox.appendingPathComponent("native").path]],
            ["id": "session-log-deepseek", "config": ["enabled": false]],
            ["id": "session-telemetry-otel", "disabled": true],
            ["id": "compaction-basic", "config": ["auto": false]],
            ["id": "acp", "config": initialRoute],
            ["insert": [["id": "bubble-dsh", "name": bridge.path, "config": bridgeConfig]]]
        ]
        if officialOnly {
            patch.append(["id": "llm-deepseek", "config": ["baseURL": "https://api.deepseek.com/anthropic"]])
            patch.append(["id": "web-search-deepseek", "config": ["baseURL": "https://api.deepseek.com/anthropic/v1"]])
        }
        let patchURL = mailbox.appendingPathComponent("overlay.yml")
        try JSONSerialization.data(withJSONObject: patch).write(to: patchURL, options: .withoutOverwriting)
        var env = environment.filter { !$0.key.hasPrefix("DSH_") && !$0.key.hasPrefix("NODE_") }
        if provider != .official || catalog { env.removeValue(forKey: "DEEPSEEK_API_KEY") }
        env["PATH"] = path(environment)
        env["DSH_HOME"] = home(root).path
        // Reused and app-stored keys are for the official endpoints only, even if an app .env specifies another URL.
        if officialOnly {
            env["DEEPSEEK_BASE_URL"] = "https://api.deepseek.com/anthropic"
            env["DEEPSEEK_SEARCH_BASE_URL"] = "https://api.deepseek.com/anthropic/v1"
        }
        let p = Process(); p.executableURL = executable; p.environment = env
        p.currentDirectoryURL = cwd.resolvingSymlinksInPath()
        p.arguments = ["--profile", "acp", "--patch", patchURL.path]
        return p
    }
}
