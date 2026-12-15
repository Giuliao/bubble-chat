import Foundation

struct AgentExecutable {
    static func directories(_ environment: [String: String]) -> [String] {
        let home = environment["HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        return (environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
            + [home + "/.local/bin", home + "/.npm-global/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    }

    static func locate(_ name: String, override: String?, environment: [String: String]) -> URL? {
        let candidates = override.flatMap { $0.isEmpty ? nil : [($0 as NSString).expandingTildeInPath] }
            ?? directories(environment).map { $0 + "/" + name }
        return candidates.first { path in
            var directory: ObjCBool = false
            let fs = FileManager.default
            return path.hasPrefix("/") && fs.fileExists(atPath: path, isDirectory: &directory)
                && !directory.boolValue && fs.isExecutableFile(atPath: path)
        }.map { URL(fileURLWithPath: $0) }
    }
}
