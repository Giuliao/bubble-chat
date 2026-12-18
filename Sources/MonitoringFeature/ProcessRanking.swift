import Darwin
import Foundation

public enum ProcessKind: String, Sendable { case app, process }

public struct RankedUsage<Value: Equatable & Sendable>: Equatable, Sendable {
    public let name: String, kind: ProcessKind, value: Value
}

/// CPU: percent of one logical core. Memory: physical footprint in bytes.
public typealias CPUUsageEntry = RankedUsage<Double>
public typealias MemoryUsageEntry = RankedUsage<UInt64>

struct ProcessValue<Value> {
    let startedAt: UInt64, value: Value
}

enum ProcessRanking {
    static let limit = 3
    struct Identity {
        let path: String?, processName: String?
    }

    static func pids() -> [pid_t] {
        let type = UInt32(PROC_ALL_PIDS)
        let size = Int(proc_listpids(type, 0, nil, 0))
        guard size > 0, !Task.isCancelled else { return [] }
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: size / stride + 128)
        let bytes = pids.withUnsafeMutableBytes { proc_listpids(type, 0, $0.baseAddress, Int32($0.count)) }
        guard bytes > 0 else { return [] }
        return pids.prefix(Int(bytes) / stride).filter { $0 > 0 }
    }

    static func usage(_ pid: pid_t) -> rusage_info_v0? {
        var info = rusage_info_v0()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V0, $0) }
        }
        return status == 0 ? info : nil
    }

    static func identify(_ pid: pid_t, _ startedAt: UInt64) -> Identity? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let path = buffer.withUnsafeMutableBytes { bytes -> String? in
            guard proc_pidpath(pid, bytes.baseAddress, UInt32(bytes.count)) > 0, let base = bytes.baseAddress else { return nil }
            return String(validatingUTF8: base.assumingMemoryBound(to: CChar.self))
        }
        let name = path == nil ? buffer.withUnsafeMutableBytes { bytes -> String? in
            guard proc_name(pid, bytes.baseAddress, UInt32(bytes.count)) > 0, let base = bytes.baseAddress else { return nil }
            return String(validatingUTF8: base.assumingMemoryBound(to: CChar.self))
        } : nil
        // The PID may have been reused between measuring usage and resolving its executable.
        guard path != nil || name != nil, startedAt != 0, usage(pid)?.ri_proc_start_abstime == startedAt else { return nil }
        return Identity(path: path, processName: name)
    }

    static func appPath(containing path: String) -> String? {
        let components = (path as NSString).pathComponents
        guard let index = components.indices.dropLast().first(where: {
            components[$0].lowercased().hasSuffix(".app") && components[$0 + 1] == "Contents"
        }) else { return nil }
        return NSString.path(withComponents: Array(components.prefix(index + 1)))
    }

    private enum Group: Hashable {
        case app(String), executable(String), process(pid_t, String)
        var key: String {
            switch self {
            case .app(let path), .executable(let path): return path
            case .process(let pid, let name): return "\(name)-\(pid)"
            }
        }
        var kind: ProcessKind { if case .app = self { return .app }; return .process }
    }

    static func rank<V: AdditiveArithmetic & Comparable & Sendable>(_ samples: [pid_t: ProcessValue<V>], minimum: V,
            identify: (pid_t, UInt64) -> Identity? = identify, appDisplayName: (String) -> String? = displayName) -> [RankedUsage<V>] {
        var totals: [Group: V] = [:]
        for (pid, sample) in samples {
            guard !Task.isCancelled else { return [] }
            guard sample.value > .zero, let identity = identify(pid, sample.startedAt) else { continue }
            let group: Group
            if let path = identity.path {
                group = appPath(containing: path).map(Group.app) ?? .executable(path)
            } else if let name = identity.processName {
                group = .process(pid, name)
            } else { continue }
            totals[group, default: .zero] += sample.value
        }
        // A system daemon should not displace an application in an application ranking.
        // Only fall back to standalone processes when no application can be identified.
        let candidates = totals.filter { $0.value >= minimum }.sorted { a, b in
            if a.key.kind != b.key.kind { return a.key.kind == .app }
            return a.value == b.value ? a.key.key < b.key.key : a.value > b.value
        }
        var result: [RankedUsage<V>] = []
        for (group, amount) in candidates {
            if result.first?.kind == .app && group.kind == .process { break }
            let name: String
            switch group {
            case .app(let path):
                name = appDisplayName(path) ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            case .executable(let path): name = URL(fileURLWithPath: path).lastPathComponent
            case .process(_, let processName): name = processName
            }
            let label = String(name.components(separatedBy: .controlCharacters).joined(separator: " ")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(64))
            guard !label.isEmpty else { continue }
            result.append(.init(name: label, kind: group.kind, value: amount))
            if result.count == limit { break }
        }
        return result
    }

    private static func displayName(_ path: String) -> String? {
        let bundle = Bundle(path: path)
        return (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
    }
}
