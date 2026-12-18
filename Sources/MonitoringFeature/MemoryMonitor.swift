import Darwin
import Foundation

public struct MemoryReading: Equatable, Sendable {
    public let usedBytes: UInt64, totalBytes: UInt64
    public var percent: Double { Double(usedBytes) / Double(totalBytes) * 100 }

    init?(usedBytes: UInt64, totalBytes: UInt64) {
        guard totalBytes > 0, usedBytes <= totalBytes else { return nil }
        self.usedBytes = usedBytes; self.totalBytes = totalBytes
    }
}

public enum HostMemory {
    public static func read() -> MemoryReading? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = vm_statistics64_data_t()
        let capacity = MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        return reading(from: info, pageSize: UInt64(vm_kernel_page_size), physicalBytes: ProcessInfo.processInfo.physicalMemory)
    }

    static func reading(from vm: vm_statistics64_data_t, pageSize: UInt64, physicalBytes: UInt64) -> MemoryReading? {
        // Exclude file-backed cache and purgeable pages. Use the actual compressor size,
        // not the amount of uncompressed data it represents. This is usage, not pressure.
        guard pageSize > 0, vm.internal_page_count >= vm.purgeable_count else { return nil }
        let pages = UInt64(vm.internal_page_count - vm.purgeable_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        let (used, overflow) = pages.multipliedReportingOverflow(by: pageSize)
        return overflow ? nil : MemoryReading(usedBytes: used, totalBytes: physicalBytes)
    }
}

public struct MemoryRule {
    public static let threshold = 90.0
    private var latched = false
    public init() {}

    public mutating func observe(_ reading: MemoryReading?) -> MonitorAlert? {
        guard let reading else { return nil }
        if reading.percent < 85 { latched = false }
        guard !latched, reading.percent > Self.threshold else { return nil }
        latched = true
        return .memory(reading)
    }
}

public enum MemoryProcessSampler {
    public static func top() async -> [MemoryUsageEntry] {
        let worker = Task.detached(priority: .utility) { () -> [MemoryUsageEntry] in
            var samples: [pid_t: ProcessValue<UInt64>] = [:]
            for pid in ProcessRanking.pids() {
                guard !Task.isCancelled else { return [] }
                guard let info = ProcessRanking.usage(pid) else { continue }
                samples[pid] = .init(startedAt: info.ri_proc_start_abstime, value: info.ri_phys_footprint)
            }
            return ProcessRanking.rank(samples, minimum: 1)
        }
        return await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
    }
}
