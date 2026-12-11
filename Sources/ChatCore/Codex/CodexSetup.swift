import Foundation
import Darwin

/// Shared executable resolution for the chat adapter and the app's login flow.
enum CodexCLI {
    static func process(configuration: Configuration, environment: [String: String]) throws -> Process {
        let fs = FileManager.default
        let home = environment["HOME"] ?? fs.homeDirectoryForCurrentUser.path
        let dirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") } +
            [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        let paths = configuration.codexPath.map { [($0 as NSString).expandingTildeInPath] } ?? dirs.map { $0 + "/codex" }
        guard let path = paths.first(where: { path in
            var directory: ObjCBool = false
            return path.hasPrefix("/") && fs.fileExists(atPath: path, isDirectory: &directory) &&
                !directory.boolValue && fs.isExecutableFile(atPath: path)
        }) else { throw ChatFailure("找不到 Codex CLI。请先安装，或在高级设置中填写并保存可执行文件路径。") }
        var env = environment; env["PATH"] = dirs.joined(separator: ":")
        if let home = configuration.codexHome {
            let path = (home as NSString).expandingTildeInPath
            var directory: ObjCBool = false
            guard path.hasPrefix("/"), fs.fileExists(atPath: path, isDirectory: &directory), directory.boolValue else {
                throw ChatFailure("Codex 配置目录不存在或不是绝对路径。")
            }
            env["CODEX_HOME"] = path
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.environment = env
        return process
    }

    static func useManagedLogin(_ process: Process) {
        for key in ["CODEX_API_KEY", "OPENAI_API_KEY", "CODEX_ACCESS_TOKEN"] {
            process.environment?.removeValue(forKey: key)
        }
    }
}

public enum CodexSetup {
    private static let fileCredentials = "cli_auth_credentials_store = \"file\""
    private static let initialConfig = Data((fileCredentials + "\n").utf8)

    public static func directory(at root: URL) -> URL {
        root.appendingPathComponent("codex-profile", isDirectory: true)
    }

    public static func usesManagedProfile(_ path: String?, at root: URL) -> Bool {
        guard let path else { return false }
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return false }
        return URL(fileURLWithPath: expanded).standardizedFileURL.path == directory(at: root).standardizedFileURL.path
    }

    /// Explicit setup only. Allow the existing app profile to be reused, but never adopt or overwrite a custom CLI config.
    public static func prepare(at root: URL, environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        try rejectLink(root)
        let config = try Configuration.prepare(at: root)
        // Check the binary before making a profile or changing the selected directory.
        var discovery = config; discovery.codexHome = nil
        _ = try CodexCLI.process(configuration: discovery, environment: environment)

        let fs = FileManager.default, home = directory(at: root)
        try rejectLink(root)
        try rejectLink(home)
        if !fs.fileExists(atPath: home.path) {
            try fs.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        try checkDirectory(home)
        let settings = home.appendingPathComponent("config.toml")
        try rejectLink(settings)
        if !fs.fileExists(atPath: settings.path) {
            try initialConfig.write(to: settings, options: .withoutOverwriting)
        }
        try validate(at: root)
        try Configuration.saveCodexHome(home.path, at: root)
    }

    static func validate(at root: URL) throws {
        let fs = FileManager.default, home = directory(at: root)
        try rejectLink(root)
        try checkDirectory(home)
        let settings = home.appendingPathComponent("config.toml")
        try rejectLink(settings)
        let attrs = try fs.attributesOfItem(atPath: settings.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.size] as? NSNumber)?.intValue == initialConfig.count,
              try Data(contentsOf: settings) == initialConfig else {
            throw ChatFailure("专用目录已有自定义配置，未覆盖。请在高级设置中使用自定义目录，或移走原设置后重试。")
        }
        let auth = home.appendingPathComponent("auth.json")
        try rejectLink(auth)
        if fs.fileExists(atPath: auth.path) {
            let attrs = try fs.attributesOfItem(atPath: auth.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  (attrs[.referenceCount] as? NSNumber)?.intValue == 1 else {
                throw ChatFailure("专用目录的登录文件不是独立的普通文件。")
            }
        }
    }

    private static func rejectLink(_ url: URL) throws {
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
            throw ChatFailure("专用 Codex 配置不能使用符号链接。")
        }
    }

    private static func checkDirectory(_ home: URL) throws {
        try rejectLink(home)
        let attrs = try FileManager.default.attributesOfItem(atPath: home.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              (attrs[.posixPermissions] as? NSNumber)?.intValue == 0o700 else {
            throw ChatFailure("专用 Codex 目录必须由当前用户拥有，且仅该用户可访问（权限 700）。")
        }
    }

    static func applyManagedLogin(to process: Process) {
        CodexCLI.useManagedLogin(process)
        process.arguments = (process.arguments ?? []) + ["-c", fileCredentials]
    }
}

/// The CLI opens the browser and owns the OAuth callback and token storage.
/// Buble never receives login URLs, codes, stdout/stderr, tokens or chat history here.
@MainActor public final class CodexLoginProcess {
    public enum Command { case status, login }
    public enum Outcome: Equatable { case exited(Int32), timedOut, cancelled, interrupted }

    private var active: Process?
    private var timeout: Task<Void, Never>?
    private var forcedOutcome: Outcome?
    private var completion: ((Outcome) -> Void)?

    public init() {}

    public func start(_ command: Command, at root: URL, environment: [String: String] = ProcessInfo.processInfo.environment,
                      completion: @escaping (Outcome) -> Void) throws {
        guard active == nil else { throw ChatFailure("已有 Codex 登录操作在进行。") }
        var config = try Configuration.prepare(at: root)
        guard CodexSetup.usesManagedProfile(config.codexHome, at: root) else {
            throw ChatFailure("请先启用 Buble Chat 专用配置，再从这里登录。")
        }
        try CodexSetup.validate(at: root)
        config.codexHome = CodexSetup.directory(at: root).path
        let process = try CodexCLI.process(configuration: config, environment: environment)
        // Run outside the user's projects, without changing the app or terminal environment.
        process.currentDirectoryURL = CodexSetup.directory(at: root)
        process.arguments = command == .status ? ["login", "status"] : ["login"]
        CodexSetup.applyManagedLogin(to: process)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let id = UUID()
        process.terminationHandler = { [weak self] p in
            let result: Outcome = p.terminationReason == .exit ? .exited(p.terminationStatus) : .interrupted
            Task { @MainActor [weak self] in self?.finish(id, outcome: result) }
        }
        try process.run()
        generation = id; active = process; forcedOutcome = nil; self.completion = completion
        timeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(command == .status ? 15 : 300)) } catch { return }
            self?.stop(.timedOut)
        }
    }

    private var generation: UUID?

    public func cancel() { stop(.cancelled) }

    private func stop(_ outcome: Outcome) {
        guard let active, active.isRunning, forcedOutcome == nil else { return }
        forcedOutcome = outcome
        active.terminate()
        // A stuck CLI must not keep the local OAuth listener alive indefinitely.
        Task { @MainActor [weak self, weak active] in
            try? await Task.sleep(for: .seconds(2))
            guard let active, self?.active === active, active.isRunning else { return }
            _ = kill(active.processIdentifier, SIGKILL)
        }
    }

    private func finish(_ id: UUID, outcome: Outcome) {
        guard generation == id else { return }
        generation = nil; timeout?.cancel(); timeout = nil; active = nil
        let resolved = forcedOutcome ?? outcome, callback = completion
        forcedOutcome = nil; completion = nil
        callback?(resolved)
    }

    deinit {
        timeout?.cancel()
        if let active, active.isRunning { active.terminate() }
    }
}
