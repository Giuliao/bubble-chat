import Darwin
import Foundation

public struct CPUUsageEntry: Equatable, Sendable {
    public enum Kind: String, Sendable { case app, process }
    public let name: String
    public let kind: Kind
    /// Activity Monitor scale: 100% is one logical CPU, not the whole Mac.
    public let percentOfCore: Double

    init(name: String, kind: Kind, percentOfCore: Double) {
        self.name = name; self.kind = kind; self.percentOfCore = percentOfCore
    }
}

struct ProcessCPUReading {
    let startedAt: UInt64, cpuNanoseconds: UInt64, sampledAt: TimeInterval

    func usage(since old: Self) -> Double? {
        let interval = sampledAt - old.sampledAt
        guard startedAt != 0, startedAt == old.startedAt, cpuNanoseconds > old.cpuNanoseconds,
              interval >= 0.3, interval <= 2.5 else { return nil }
        return Double(cpuNanoseconds - old.cpuNanoseconds) / (interval * 10_000_000)
    }
}

public enum CPUProcessSampler {
    static let limit = 3
    private static let timebase: mach_timebase_info_data_t = {
        var value = mach_timebase_info_data_t()
        mach_timebase_info(&value)
        return value
    }()

    static func cpuNanoseconds(absoluteTime: UInt64, timebase: mach_timebase_info_data_t) -> UInt64? {
        guard timebase.numer > 0, timebase.denom > 0 else { return nil }
        let product = absoluteTime.multipliedFullWidth(by: UInt64(timebase.numer))
        let divisor = UInt64(timebase.denom)
        guard product.high < divisor else { return nil }
        return divisor.dividingFullWidth(product).quotient
    }

    /// No periodic process sweep; the coordinator calls this once per CPU alert.
    public static func top() async -> [CPUUsageEntry] {
        let worker = Task.detached(priority: .utility) {
            let first = snapshot()
            guard !first.isEmpty else { return [CPUUsageEntry]() }
            do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return [] }
            return rank(before: first, after: snapshot(), identify: identify)
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }

    private static func snapshot() -> [pid_t: ProcessCPUReading] {
        guard !Task.isCancelled else { return [:] }
        let type = UInt32(PROC_ALL_PIDS)
        let size = Int(proc_listpids(type, 0, nil, 0))
        guard size > 0 else { return [:] }
        // Headroom for processes started between sizing and filling the buffer.
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: size / stride + 128)
        let bytes = pids.withUnsafeMutableBytes { proc_listpids(type, 0, $0.baseAddress, Int32($0.count)) }
        guard bytes > 0 else { return [:] }
        var readings: [pid_t: ProcessCPUReading] = [:]
        for pid in pids.prefix(Int(bytes) / stride) where pid > 0 && pid != getpid() {
            guard !Task.isCancelled else { return [:] }
            readings[pid] = read(pid)
        }
        return readings
    }

    private static func read(_ pid: pid_t) -> ProcessCPUReading? {
        var info = rusage_info_v0()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V0, $0) }
        }
        guard status == 0 else { return nil }
        // libproc returns Mach absolute-time units here. On Apple Silicon, treating
        // them as nanoseconds undercounts a fully occupied core by about 42×.
        let (ticks, overflow) = info.ri_user_time.addingReportingOverflow(info.ri_system_time)
        guard !overflow, let nanoseconds = cpuNanoseconds(absoluteTime: ticks, timebase: timebase) else { return nil }
        return ProcessCPUReading(startedAt: info.ri_proc_start_abstime, cpuNanoseconds: nanoseconds,
                                 sampledAt: ProcessInfo.processInfo.systemUptime)
    }

    struct Identity {
        let path: String?
        let processName: String?
    }

    private static func identify(_ pid: pid_t, _ startedAt: UInt64) -> Identity? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let path = buffer.withUnsafeMutableBytes { bytes -> String? in
            guard proc_pidpath(pid, bytes.baseAddress, UInt32(bytes.count)) > 0, let base = bytes.baseAddress else { return nil }
            return String(validatingUTF8: base.assumingMemoryBound(to: CChar.self))
        }
        let name = path == nil ? buffer.withUnsafeMutableBytes { bytes -> String? in
            guard proc_name(pid, bytes.baseAddress, UInt32(bytes.count)) > 0, let base = bytes.baseAddress else { return nil }
            return String(validatingUTF8: base.assumingMemoryBound(to: CChar.self))
        } : nil
        // Don't attach a new process name to a reused PID from the second sample.
        guard path != nil || name != nil, read(pid)?.startedAt == startedAt else { return nil }
        return Identity(path: path, processName: name)
    }

    static func appPath(containing path: String) -> String? {
        let components = (path as NSString).pathComponents
        // For helpers nested in a bundle, attribute them to the outer application.
        guard let index = components.indices.dropLast().first(where: {
            components[$0].lowercased().hasSuffix(".app") && components[$0 + 1] == "Contents"
        }) else { return nil }
        return NSString.path(withComponents: Array(components.prefix(index + 1)))
    }

    static func rank(before: [pid_t: ProcessCPUReading], after: [pid_t: ProcessCPUReading],
                     identify: (pid_t, UInt64) -> Identity?, appDisplayName: (String) -> String? = displayName) -> [CPUUsageEntry] {
        enum Group: Hashable {
            case app(String), executable(String), process(pid_t, String)
            var key: String {
                switch self {
                case .app(let path), .executable(let path): return path
                case .process(let pid, let name): return "\(name)-\(pid)"
                }
            }
        }
        var usage: [Group: Double] = [:]
        for (pid, current) in after {
            guard !Task.isCancelled else { return [] }
            guard let old = before[pid], let percent = current.usage(since: old),
                  let identity = identify(pid, current.startedAt) else { continue }
            let group: Group
            if let path = identity.path {
                group = appPath(containing: path).map(Group.app) ?? .executable(path)
            } else if let name = identity.processName {
                group = .process(pid, name)
            } else { continue }
            usage[group, default: 0] += percent
        }
        let sorted = usage.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key.key < rhs.key.key : lhs.value > rhs.value
        }
        var result: [CPUUsageEntry] = []
        for (group, percent) in sorted where percent >= 0.5 {
            let name: String, kind: CPUUsageEntry.Kind
            switch group {
            case .app(let path):
                name = appDisplayName(path) ?? (URL(fileURLWithPath: path).lastPathComponent as NSString).deletingPathExtension
                kind = .app
            case .executable(let path): name = URL(fileURLWithPath: path).lastPathComponent; kind = .process
            case .process(_, let processName): name = processName; kind = .process
            }
            let label = String(name.components(separatedBy: .controlCharacters).joined(separator: " ")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(64))
            guard !label.isEmpty else { continue }
            result.append(CPUUsageEntry(name: label, kind: kind, percentOfCore: percent))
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
