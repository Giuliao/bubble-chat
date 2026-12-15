import Foundation

struct AgentExecutable {
    static func homeDirectory(_ environment: [String: String]) -> String {
        environment["HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
            ?? FileManager.default.homeDirectoryForCurrentUser.path
    }

    static func directories(_ environment: [String: String]) -> [String] {
        let home = homeDirectory(environment)
        return (environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
            + [home + "/.local/bin", home + "/.npm-global/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    }

    static func locate(_ name: String, override: String?, environment: [String: String]) -> URL? {
        let home = homeDirectory(environment)
        let standard = directories(environment)
        let extra = name == "mcode" ? [home + "/.minimax-code/bin"] : []
        let candidates = override.flatMap { $0.isEmpty ? nil : [($0 as NSString).expandingTildeInPath] }
            ?? (standard + extra).map { $0 + "/" + name }
        return candidates.first(where: isExecutable).map { URL(fileURLWithPath: $0) }
    }

    static func isExecutable(_ path: String) -> Bool {
        var directory: ObjCBool = false
        let fs = FileManager.default
        return path.hasPrefix("/") && fs.fileExists(atPath: path, isDirectory: &directory)
            && !directory.boolValue && fs.isExecutableFile(atPath: path)
    }
}
