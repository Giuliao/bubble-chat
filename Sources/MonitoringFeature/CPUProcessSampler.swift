import Darwin
import Foundation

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
            return rank(before: first, after: snapshot())
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }

    private static func snapshot() -> [pid_t: ProcessCPUReading] {
        var readings: [pid_t: ProcessCPUReading] = [:]
        for pid in ProcessRanking.pids() {
            guard !Task.isCancelled else { return [:] }
            guard let info = ProcessRanking.usage(pid) else { continue }
            // libproc returns Mach absolute-time units, not nanoseconds on Apple Silicon.
            let (ticks, overflow) = info.ri_user_time.addingReportingOverflow(info.ri_system_time)
            guard !overflow, let ns = cpuNanoseconds(absoluteTime: ticks, timebase: timebase) else { continue }
            readings[pid] = .init(startedAt: info.ri_proc_start_abstime, cpuNanoseconds: ns, sampledAt: ProcessInfo.processInfo.systemUptime)
        }
        return readings
    }

    static func rank(before: [pid_t: ProcessCPUReading], after: [pid_t: ProcessCPUReading],
                     identify: (pid_t, UInt64) -> ProcessRanking.Identity? = ProcessRanking.identify) -> [CPUUsageEntry] {
        var values: [pid_t: ProcessValue<Double>] = [:]
        for (pid, current) in after {
            guard let old = before[pid], let percent = current.usage(since: old) else { continue }
            values[pid] = .init(startedAt: current.startedAt, value: percent)
        }
        return ProcessRanking.rank(values, minimum: 0.5, identify: identify)
    }
}
