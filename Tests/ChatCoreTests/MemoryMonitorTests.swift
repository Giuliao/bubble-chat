@testable import MonitoringFeature
import Darwin
import Foundation
import Testing

struct MemoryMonitorTests {
    @Test func hostMemoryAndAccountingExcludeReclaimablePages() throws {
        let real = try #require(HostMemory.read())
        #expect(real.usedBytes > 0 && real.usedBytes <= real.totalBytes)
        var vm = vm_statistics64_data_t()
        vm.internal_page_count = 50; vm.purgeable_count = 5; vm.wire_count = 10; vm.compressor_page_count = 7
        vm.external_page_count = 22; vm.total_uncompressed_pages_in_compressor = 100
        let sample = try #require(HostMemory.reading(from: vm, pageSize: 4096, physicalBytes: 409600))
        #expect(sample.percent == 62)
        #expect(HostMemory.reading(from: vm, pageSize: 0, physicalBytes: 100) == nil)
        #expect(HostMemory.reading(from: vm, pageSize: 4096, physicalBytes: 0) == nil)
        #expect(HostMemory.reading(from: vm, pageSize: 4096, physicalBytes: 4096) == nil)
    }

    @Test func memoryAlertsImmediatelyAboveThresholdAndRearmsOnlyAfterRecovery() throws {
        func reading(_ n: UInt64) throws -> MemoryReading { try #require(MemoryReading(usedBytes: n, totalBytes: 1000)) }
        var rule = MemoryRule()
        let exact = try reading(900), high = try reading(901), lowerEdge = try reading(850), recovered = try reading(849)
        #expect(rule.observe(exact) == nil)
        #expect(rule.observe(high) == .memory(high))
        #expect(rule.observe(nil) == nil)
        #expect(rule.observe(high) == nil)
        #expect(rule.observe(lowerEdge) == nil)
        #expect(rule.observe(high) == nil)
        #expect(rule.observe(recovered) == nil)
        #expect(rule.observe(high) == .memory(high))
    }

    @Test func memoryRankingCombinesFootprintsAndOnlyFallsBackWhenNoAppsAreFound() {
        let samples: [pid_t: ProcessValue<UInt64>] = [1: .init(startedAt: 1, value: 600), 2: .init(startedAt: 2, value: 500),
            3: .init(startedAt: 3, value: 1000), 4: .init(startedAt: 4, value: 2000), 5: .init(startedAt: 5, value: 3000)]
        let paths: [pid_t: String] = [1: "/mock/Editor.app/Contents/MacOS/App", 2: "/mock/Editor.app/Contents/Helpers/Worker.app/Contents/MacOS/Worker",
            3: "/mock/Browser.app/Contents/MacOS/App", 4: "/mock/private-engine"]
        let ranked = ProcessRanking.rank(samples, minimum: 1, identify: { pid, _ in paths[pid].map { .init(path: $0, processName: nil) } }, appDisplayName: { _ in nil })
        #expect(ranked.map(\.name) == ["Editor", "Browser"])
        #expect(ranked.map(\.value) == [1100, 1000])
        let processes = ProcessRanking.rank(samples, minimum: 1, identify: { pid, _ in
            pid == 4 ? .init(path: nil, processName: "private-engine") : nil
        })
        #expect(processes == [.init(name: "private-engine", kind: .process, value: 2000)])
    }

    @Test func memoryAlertUsesRealUnitsAndSeparatesLocalNamesFromAdvice() throws {
        let sample = try #require(MemoryReading(usedBytes: 9_400_000_000, totalBytes: 10_000_000_000))
        let alert = MonitorAlert.memory(sample, top: [.init(name: "Example Browser", kind: .app, value: 2_000_000_000)])
        let local = alert.notification(agentAdvice: "先保存并关闭不用的标签页，再观察内存压力。")
        #expect(local.contains("Example Browser") && local.contains("GB") && local.contains("Agent 建议："))
        let context = alert.notification(includeAppNames: false, includeProcessNames: false)
        #expect(context.contains("应用 #1") && !context.contains("Example Browser"))
        #expect(!alert.advicePrompt().contains("Example Browser"))
        let named = try #require(try JSONSerialization.jsonObject(with: alert.payload(shareAppNames: true)) as? [String: Any])
        #expect(named["type"] as? String == "memory_high" && named["usage_percent"] as? Double == 94)
        let row = try #require((named["top_memory"] as? [[String: Any]])?.first)
        #expect(row["app_name"] as? String == "Example Browser" && row["footprint_bytes"] as? UInt64 == 2_000_000_000)
        let fallback = MonitorAlert.memory(sample, top: [.init(name: "private-worker", kind: .process, value: 4_000_000)])
        #expect(fallback.notification().contains("进程排行") && !fallback.advicePrompt(shareAppNames: true).contains("private-worker"))
        #expect(MonitorAlert.memory(sample).notification().contains("暂未获取到占用排行"))
    }

    @Test func existingCPUPermissionDoesNotEnableMemoryOrShareItsNames() throws {
        let legacy = Data(#"{"cpuEnabled":true,"weatherEnabled":false,"piAdviceEnabled":true,"shareCPUAppNames":true,"temperatureChange":8}"#.utf8)
        var options = try JSONDecoder().decode(MonitorOptions.self, from: legacy)
        #expect(options.cpuEnabled && options.shareCPUAppNames == true && options.piAdviceEnabled && options.temperatureChange == 8)
        #expect(!options.memorySettings.enabled && !options.memorySettings.shareAppNames)
        options.memorySettings.enabled = true
        let restored = try JSONDecoder().decode(MonitorOptions.self, from: JSONEncoder().encode(options))
        #expect(restored == options && restored.memorySettings.enabled && !restored.memorySettings.shareAppNames)
    }
}
