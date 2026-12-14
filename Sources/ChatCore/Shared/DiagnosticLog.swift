import Foundation

/// Callers supply only fixed event names, counters and generated correlation IDs. No payloads.
public final class DiagnosticLog {
    public let file: URL
    private let previous: URL, limit: Int
    private let queue = DispatchQueue(label: "bubble.diagnostics", qos: .utility)
    private let clock = ISO8601DateFormatter()
    private var failed = false
    public init(root: URL, limit: Int = 256 * 1024) {
        file = root.appendingPathComponent("diagnostics.log")
        previous = root.appendingPathComponent("diagnostics.previous.log")
        self.limit = max(256, limit)
    }
    public func note(_ event: String) {
        let time = Date()
        queue.async { [self] in
            do {
                let fs = FileManager.default
                let bytes = Data((clock.string(from: time) + " " + event + "\n").utf8)
                guard bytes.count <= limit else { return }
                if !fs.fileExists(atPath: file.path) {
                    try fs.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                }
                let size = (try? fs.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
                if size + bytes.count > limit {
                    try? fs.removeItem(at: previous)
                    try fs.moveItem(at: file, to: previous)
                }
                if !fs.fileExists(atPath: file.path) {
                    guard fs.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
                }
                let handle = try FileHandle(forWritingTo: file); defer { try? handle.close() }
                try handle.seekToEnd(); try handle.write(contentsOf: bytes); failed = false
            } catch { failed = true }
        }
    }
    public func tail(lines: Int = 200) -> String {
        queue.sync {
            let current = (try? Data(contentsOf: file)) ?? Data()
            var recent = String(decoding: current, as: UTF8.self).split(separator: "\n")
            let count = max(0, lines)
            if recent.count < count, let older = try? Data(contentsOf: previous) {
                let preceding = String(decoding: older, as: UTF8.self).split(separator: "\n")
                recent.insert(contentsOf: preceding.suffix(count - recent.count), at: 0)
            }
            let tail = recent.suffix(count).joined(separator: "\n")
            return failed ? "无法写入诊断日志，请检查配置目录。\n" + tail : tail
        }
    }
}
