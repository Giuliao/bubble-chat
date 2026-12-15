import Foundation

public struct ChatFailure: LocalizedError {
    public let errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}

public struct Configuration: Decodable, Equatable {
    public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/bubble-chat", isDirectory: true)
    }
    public var codexPath: String?
    public var codexModel: String?
    public var codexHome: String?
    public var dshPath: String?
    public var dshModel: String?
    public var dshProvider: DSHProvider?
    public var dshTraexModel: String?
    public var dshDiscoveredModel: String?
    public var mcodePath: String?
    public var mcodePermission: AgentPermission?
    public var dshPermission: AgentPermission?
    public var piPath: String?
    public var model: String?
    // nil: let pi resolve its own profile, including an inherited PI_CODING_AGENT_DIR.
    public var piAgentDir: String?
    public var loadPiExtensions: Bool?
    public var piPermission: AgentPermission?
    public var codexPermission: AgentPermission?

    var selectedDSHModel: String? {
        switch dshProvider ?? .official {
        case .official: return dshModel ?? DSHRuntime.defaultModel
        case .traex: return dshTraexModel
        default: return dshDiscoveredModel
        }
    }

    static func read(at root: URL) throws -> Configuration {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: root.appendingPathComponent("app.json")))
    }

    public static func prepare(at root: URL) throws -> Configuration {
        let fs = FileManager.default
        for dir in [root, root.appendingPathComponent("sessions"), root.appendingPathComponent("workspace")] {
            try fs.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let file = root.appendingPathComponent("app.json")
        if !fs.fileExists(atPath: file.path) {
            try Data("{\n  \"piPath\": null,\n  \"model\": null\n}\n".utf8).write(to: file, options: .withoutOverwriting)
        }
        do { return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file)) }
        catch { throw ChatFailure("无法读取 \(file.path)：\(error.localizedDescription)") }
    }

    /// Update only app-owned connection keys, never the shared CLI profiles.
    public func saveConnection(at root: URL) throws {
        let file = root.appendingPathComponent("app.json")
        let data = try Data(contentsOf: file)
        guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ChatFailure("app.json 不是有效的配置对象，未写入。") }
        for (key, text) in [("piPath", piPath), ("piAgentDir", piAgentDir), ("model", model), ("codexPath", codexPath), ("codexModel", codexModel), ("codexHome", codexHome),
                            ("piPermission", piPermission?.rawValue), ("codexPermission", codexPermission?.rawValue),
                            ("dshPath", dshPath), ("dshModel", dshModel), ("dshProvider", dshProvider?.rawValue),
                            ("dshTraexModel", dshTraexModel), ("dshDiscoveredModel", dshDiscoveredModel), ("dshPermission", dshPermission?.rawValue),
                            ("mcodePath", mcodePath), ("mcodePermission", mcodePermission?.rawValue)] {
            let v = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if v.isEmpty { json.removeValue(forKey: key) } else { json[key] = v }
        }
        if let loadPiExtensions { json["loadPiExtensions"] = loadPiExtensions } else { json.removeValue(forKey: "loadPiExtensions") }
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: file, options: .atomic)
    }

    /// Change only the profile pointer, preserving the current on-disk connection options.
    static func saveCodexHome(_ home: String, at root: URL) throws {
        let file = root.appendingPathComponent("app.json")
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) == nil else {
            throw ChatFailure("应用配置文件不能使用符号链接。")
        }
        let data = try Data(contentsOf: file)
        guard var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ChatFailure("app.json 不是有效的配置对象，未写入。")
        }
        if json["codexHome"] as? String == home { return }
        json["codexHome"] = home
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: file, options: .atomic)
    }

    public func launch(root: URL, environment: [String: String] = ProcessInfo.processInfo.environment, isolatedAdvice: Bool = false) throws -> Process {
        try launch(root: root, environment: environment, isolatedAdvice: isolatedAdvice, sessionFile: nil, bridgeToken: nil)
    }

    func launch(root: URL, environment: [String: String], isolatedAdvice: Bool = false, sessionFile: URL?, bridgeToken: String?) throws -> Process {
        let fs = FileManager.default
        var env = environment
        var dirs = AgentExecutable.directories(environment)
        guard let executable = AgentExecutable.locate("pi", override: piPath, environment: environment) else {
            throw ChatFailure("找不到 Pi CLI。请安装 Pi 或在「Agent 连接」指定可执行文件路径。")
        }
        if piPath != nil { dirs.insert(executable.deletingLastPathComponent().path, at: 0) }
        env["PATH"] = dirs.joined(separator: ":")
        if let value = piAgentDir, !value.isEmpty {
            let path = (value as NSString).expandingTildeInPath
            var dir: ObjCBool = false
            guard path.hasPrefix("/"), fs.fileExists(atPath: path, isDirectory: &dir), dir.boolValue else {
                throw ChatFailure("app.json 的 piAgentDir 必须指向已有 pi 配置目录。")
            }
            env["PI_CODING_AGENT_DIR"] = path
        }
        env["PI_CODING_AGENT_SESSION_DIR"] = root.appendingPathComponent("sessions").path
        let proc = Process()
        proc.environment = env
        proc.executableURL = executable
        proc.currentDirectoryURL = root.appendingPathComponent("workspace", isDirectory: true)
        let primary = !isolatedAdvice && bridgeToken != nil
        proc.arguments = ["--mode", "rpc"]
        if !primary {
            proc.arguments! += ["--no-tools", "--no-skills", "--no-context-files", "--no-prompt-templates", "--no-approve"]
        } else if piPermission != .fullAccess {
            env["BUBBLE_PI_APPROVE_TOOLS"] = "1"
        }
        if !primary || piPermission == .fullAccess { env.removeValue(forKey: "BUBBLE_PI_APPROVE_TOOLS") }
        if isolatedAdvice { proc.arguments! += ["--no-session"] }
        else {
            proc.arguments! += ["--session-dir", root.appendingPathComponent("sessions").path]
            if let sessionFile { proc.arguments! += ["--session", sessionFile.path] }
            else { proc.arguments!.append("--continue") }
        }
        if isolatedAdvice || loadPiExtensions != true {
            proc.arguments!.append("--no-extensions")
            if primary { proc.arguments! += ["--extension", "builtin:mcp"] }
        }
        if !isolatedAdvice, let bridgeToken {
            guard let bridge = Bundle.main.url(forResource: "bubble-session", withExtension: "ts")
                ?? Bundle.module.url(forResource: "bubble-session", withExtension: "ts") else {
                throw ChatFailure("应用缺少 pi 会话桥接资源，请重新构建。")
            }
            env["BUBBLE_SESSION_BRIDGE_TOKEN"] = bridgeToken; proc.environment = env
            proc.arguments! += ["--extension", bridge.path]
        }
        if let model, !model.isEmpty { proc.arguments! += ["--model", model] }
        return proc
    }
}
