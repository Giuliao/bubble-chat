import Foundation
import Darwin

/// Discover executable paths only. Never run the discovered CLIs, import the shell
/// environment, or interpret aliases, functions, or relative command names.
enum LoginShellDiscovery {
    static func accountShell() -> URL? {
        var entry = passwd(), result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16_384)
        return buffer.withUnsafeMutableBufferPointer {
            guard getpwuid_r(getuid(), &entry, $0.baseAddress, $0.count, &result) == 0,
                  result != nil, let value = entry.pw_shell else { return nil }
            let path = String(cString: value)
            return AgentExecutable.isExecutable(path) ? URL(fileURLWithPath: path) : nil
        }
    }

    static func discover(_ names: [String], environment: [String: String], shell: URL? = nil,
                         timeout: TimeInterval = 5) -> [String: URL] {
        guard let shell = shell ?? accountShell() else { return [:] }
        let names = Array(Set(names)).sorted().filter { $0.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression) != nil }
        guard !names.isEmpty else { return [:] }
        let marker = "BUBBLE_CLI_\(UUID().uuidString)_"
        let lines: [String]
        switch shell.lastPathComponent {
        case "zsh":
            lines = names.map { "builtin printf '\\n\(marker)\($0)\\t%s\\n' \"$(builtin whence -p \($0) 2>/dev/null)\"" }
        case "bash":
            lines = names.map { "builtin printf '\\n\(marker)\($0)\\t%s\\n' \"$(builtin type -P \($0) 2>/dev/null)\"" }
        case "fish":
            lines = names.map { "set -l bubble_cli (command -s \($0) 2>/dev/null); builtin printf '\\n\(marker)\($0)\\t%s\\n' \"$bubble_cli\"" }
        case "sh", "dash", "ksh":
            lines = names.map { "printf '\\n\(marker)\($0)\\t%s\\n' \"$(command -v \($0) 2>/dev/null)\"" }
        default:
            return [:]
        }

        let output = Pipe()
        let reader = output.fileHandleForReading
        defer { try? reader.close() }
        let fd = reader.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { return [:] }
        let child = Process()
        child.executableURL = shell; child.arguments = ["-i", "-l", "-c", lines.joined(separator: "\n")]
        child.currentDirectoryURL = URL(fileURLWithPath: AgentExecutable.homeDirectory(environment), isDirectory: true)
        child.environment = environment
        child.standardInput = FileHandle.nullDevice; child.standardOutput = output; child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { return [:] }
        try? output.fileHandleForWriting.close()

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var data = Data(), bytes = [UInt8](repeating: 0, count: 8192)
        while ProcessInfo.processInfo.systemUptime < deadline {
            let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                data.append(contentsOf: bytes.prefix(count))
                // Shell startup messages are not protocol data. Retain only a bounded tail.
                if data.count > 131_072 { data.removeFirst(data.count - 131_072) }
            } else if count == 0 || !child.isRunning { break }
            else if errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK { break }
            else { Thread.sleep(forTimeInterval: 0.02) }
        }
        // Do not wait for stdout EOF from unrelated descendants of startup scripts.
        if child.isRunning {
            child.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) {
                if child.isRunning { _ = kill(child.processIdentifier, SIGKILL) }
            }
        }
        return parse(data, marker: marker, names: Set(names))
    }

    private static func parse(_ data: Data, marker: String, names: Set<String>) -> [String: URL] {
        var found: [String: URL] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix(marker) {
            let fields = line.dropFirst(marker.count).split(separator: "\t", maxSplits: 1)
            guard fields.count == 2 else { continue }
            let name = String(fields[0]), path = String(fields[1])
            guard names.contains(name), (path as NSString).lastPathComponent == name, !path.contains(":"),
                  path.rangeOfCharacter(from: .controlCharacters) == nil, AgentExecutable.isExecutable(path) else { continue }
            found[name] = URL(fileURLWithPath: path)
        }
        return found
    }
}
