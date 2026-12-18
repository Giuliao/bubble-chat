import Darwin
import Foundation

public struct DiskMonitorOptions: Codable, Equatable {
    public var enabled = false
    public var thresholdGB = 20
    public static let range = 1...10_000
    public var effectiveGB: Int { Self.range.contains(thresholdGB) ? thresholdGB : 20 }
    public init() {}
}

public struct DiskSpaceRule {
    private var low = false
    public init() {}
    public mutating func shouldAnalyze(available: Int64?, thresholdGB: Int) -> Bool {
        guard let available, available >= 0, DiskMonitorOptions.range.contains(thresholdGB) else { return false }
        let nowLow = available < Int64(thresholdGB) * 1_000_000_000
        defer { low = nowLow }
        return nowLow && !low
    }
}

/// Inventory boundaries, not cleanup recommendations. The model evaluates the actual files.
public enum CleanupSource: String, CaseIterable, Sendable {
    case caches = "Library/Caches"
    case logs = "Library/Logs"
    case downloads = "Downloads"
    case builds = "Library/Developer/Xcode/DerivedData"
    case toolCaches = ".cache"
}

private struct FileStamp: Equatable, Sendable {
    let device: dev_t, inode: ino_t, size: Int64, bytes: Int64
    let modified: Int, modifiedNS: Int, changed: Int, changedNS: Int

    init?(_ s: stat, device: dev_t) {
        guard (s.st_mode & S_IFMT) == S_IFREG, s.st_uid == getuid(), s.st_dev == device,
              s.st_nlink == 1, s.st_blocks > 0 else { return nil }
        self.device = device; inode = s.st_ino; size = s.st_size; bytes = s.st_blocks * 512
        modified = s.st_mtimespec.tv_sec; modifiedNS = s.st_mtimespec.tv_nsec
        changed = s.st_ctimespec.tv_sec; changedNS = s.st_ctimespec.tv_nsec
    }
}

public struct CleanupFile: Identifiable, Sendable {
    public let id = UUID()
    public let source: CleanupSource
    fileprivate let path: String, stamp: FileStamp
    public var relativePath: String { source.rawValue + "/" + path }
    public let ageDays: Int
    public var bytes: Int64 { stamp.bytes }
}

public struct DiskReport: Identifiable, Sendable {
    public let id = UUID()
    public let files: [CleanupFile]
    public let limited: Bool, incomplete: Bool
}

public struct CleanupOutcome: Sendable {
    public fileprivate(set) var removed = 0, skipped = 0, failed = 0
}

/// No shell, recursive removal or path input from the UI. Only this service can mint candidates.
public struct DiskCleanupService: Sendable {
    private let home: URL
    private let entryLimit: Int, resultLimit: Int
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.init(home: home, entryLimit: 25_000, resultLimit: 40)
    }
    private let capacityReading: @Sendable (URL) -> Int64?
    init(home: URL, entryLimit: Int, resultLimit: Int,
         capacityReading: @escaping @Sendable (URL) -> Int64? = { volumeCapacity(at: $0) }) {
        self.home = home; self.entryLimit = entryLimit; self.resultLimit = resultLimit
        self.capacityReading = capacityReading
    }
    public func availableBytes() async -> Int64? { capacityReading(home) }
    private static func volumeCapacity(at home: URL) -> Int64? {
        var fs = statfs()
        guard statfs(home.path, &fs) == 0 else { return nil }
        return Int64(fs.f_bavail) * Int64(fs.f_bsize)
    }

    public func analyze(now: Date = Date()) async throws -> DiskReport {
        let base = open(home.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard base >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { close(base) }
        var host = stat()
        guard fstat(base, &host) == 0 else { throw CocoaError(.fileReadUnknown) }
        // Bound both model context and inventory memory while keeping the largest observed files.
        func precedes(_ a: CleanupFile, _ b: CleanupFile) -> Bool {
            a.bytes == b.bytes ? a.relativePath < b.relativePath : a.bytes > b.bytes
        }
        var files = [CleanupFile](), limited = false, incomplete = false
        for source in CleanupSource.allCases {
            try Task.checkCancellation()
            let fd = openat(base, source.rawValue, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard fd >= 0 else { if errno != ENOENT { incomplete = true }; continue }
            defer { close(fd) }
            var directory = stat()
            guard fstat(fd, &directory) == 0, directory.st_dev == host.st_dev else { incomplete = true; continue }
            var budget = entryLimit
            // Walk relative to opened directories. Never traverse symlinks or mounted volumes.
            func visit(_ parent: Int32, prefix: String, depth: Int) throws {
                guard depth <= 64 else { limited = true; return }
                let copy = dup(parent)
                guard copy >= 0 else { incomplete = true; return }
                guard let stream = fdopendir(copy) else { close(copy); incomplete = true; return }
                defer { closedir(stream) }
                while true {
                    try Task.checkCancellation()
                    errno = 0
                    guard let entry = readdir(stream) else { if errno != 0 { incomplete = true }; return }
                    let name = withUnsafeBytes(of: &entry.pointee.d_name) { bytes in
                        String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8)
                    }
                    guard let name, name != ".", name != ".." else { continue }
                    guard budget > 0 else { limited = true; return }; budget -= 1
                    guard !name.hasPrefix(".") else { continue }
                    var s = stat()
                    guard fstatat(parent, name, &s, AT_SYMLINK_NOFOLLOW) == 0 else { incomplete = true; continue }
                    guard s.st_dev == host.st_dev else { continue }
                    let path = prefix + name
                    if (s.st_mode & S_IFMT) == S_IFDIR {
                        let child = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                        guard child >= 0 else { incomplete = true; continue }
                        defer { close(child) }
                        var actual = stat()
                        guard fstat(child, &actual) == 0, actual.st_dev == host.st_dev, actual.st_ino == s.st_ino else { incomplete = true; continue }
                        try visit(child, prefix: path + "/", depth: depth + 1)
                    } else if let stamp = FileStamp(s, device: host.st_dev) {
                        let age = max(0, Int((now.timeIntervalSince1970 - Double(stamp.modified)) / 86_400))
                        files.append(CleanupFile(source: source, path: path, stamp: stamp, ageDays: age))
                        if files.count >= resultLimit * 2 {
                            files.sort(by: precedes); files.removeLast(files.count - resultLimit); limited = true
                        }
                    }
                }
            }
            try visit(fd, prefix: "", depth: 0)
        }
        files.sort(by: precedes)
        return DiskReport(files: Array(files.prefix(resultLimit)), limited: limited || files.count > resultLimit, incomplete: incomplete)
    }

    public func cleanConfirmed(_ report: DiskReport, selected: Set<UUID>) async -> CleanupOutcome {
        var result = CleanupOutcome()
        let base = open(home.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard base >= 0 else { result.skipped = report.files.filter { selected.contains($0.id) }.count; return result }
        defer { close(base) }
        for item in report.files where selected.contains(item.id) {
            guard !Task.isCancelled else { result.skipped += 1; continue }
            let relative = item.relativePath as NSString
            let parent = openat(base, relative.deletingLastPathComponent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard parent >= 0 else { result.skipped += 1; continue }
            defer { close(parent) }
            let name = relative.lastPathComponent
            var s = stat()
            guard fstatat(parent, name, &s, AT_SYMLINK_NOFOLLOW) == 0,
                  FileStamp(s, device: item.stamp.device) == item.stamp else {
                result.skipped += 1; continue
            }
            if unlinkat(parent, name, 0) == 0 { result.removed += 1 } else { result.failed += 1 }
        }
        return result
    }
}
