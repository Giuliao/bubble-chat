@testable import MonitoringFeature
import Darwin
import Foundation
import Testing
@testable import ChatCore

struct MonitorTests {
    @Test func hostCPUAndCounterDeltas() throws {
        _ = try #require(HostCPU.read())
        let old = CPUReading(idle: 10, user: .max, system: 12, nice: 1)
        let new = CPUReading(idle: 11, user: 3, system: 15, nice: 3)
        #expect(new.usage(since: old) == 90)
        #expect(old.usage(since: old) == nil)
    }
    @Test func thresholdDurationAndRecovery() {
        var r = CPURule()
        for _ in 0..<9 { #expect(r.observe(percent: 95, interval: 1) == nil) }
        #expect(r.observe(percent: 90, interval: 1) == nil)
        for _ in 0..<9 { #expect(r.observe(percent: 98, interval: 1) == nil) }
        #expect(r.observe(percent: 99, interval: 8) == nil)
        for _ in 0..<9 { #expect(r.observe(percent: 99, interval: 1) == nil) }
        #expect(r.observe(percent: 95, interval: 1) == .cpu(latest: 95, peak: 99, duration: 10))
        for _ in 0..<30 { #expect(r.observe(percent: 96, interval: 1) == nil) }
        for _ in 0..<15 { #expect(r.observe(percent: 79, interval: 1) == nil) }
        for _ in 0..<9 { #expect(r.observe(percent: 91, interval: 1) == nil) }
        #expect(r.observe(percent: 91, interval: 1) != nil)
    }
    @Test func convertsMachAbsoluteUnitsBeforeComparingToElapsedSeconds() {
        let arm = mach_timebase_info_data_t(numer: 125, denom: 3)
        let identity = mach_timebase_info_data_t(numer: 1, denom: 1)
        #expect(CPUProcessSampler.cpuNanoseconds(absoluteTime: 7_200_000, timebase: arm) == 300_000_000)
        #expect(CPUProcessSampler.cpuNanoseconds(absoluteTime: 300_000_000, timebase: identity) == 300_000_000)
        #expect(CPUProcessSampler.cpuNanoseconds(absoluteTime: UInt64.max, timebase: identity) == UInt64.max)
        #expect(CPUProcessSampler.cpuNanoseconds(absoluteTime: UInt64.max, timebase: arm) == nil)
    }

    @Test func processCPUUsesRecentCounterDeltasAndRejectsReusedPIDs() {
        let before = ProcessCPUReading(startedAt: 11, cpuNanoseconds: 8_000_000_000, sampledAt: 20)
        func reading(start: UInt64 = 11, counter: UInt64, at time: Double = 20.5) -> ProcessCPUReading {
            ProcessCPUReading(startedAt: start, cpuNanoseconds: counter, sampledAt: time)
        }
        #expect(reading(counter: 8_750_000_000).usage(since: before) == 150)
        #expect(reading(start: 12, counter: 9_000_000_000).usage(since: before) == nil)
        #expect(reading(counter: 1).usage(since: before) == nil)
        #expect(reading(counter: 9_000_000_000, at: 24).usage(since: before) == nil)
    }

    @Test func rankingCombinesNestedHelpersBeforeApplyingLimit() {
        let paths: [Int32: String] = [
            1: "/Applications/Example.app/Contents/MacOS/Example",
            2: "/Applications/Example.app/Contents/Frameworks/Worker.app/Contents/MacOS/Worker",
            3: "/Applications/Other.app/Contents/MacOS/Other",
            4: "/private/tmp/test-compiler",
            5: "/Applications/Less.app/Contents/MacOS/Less",
            6: "/Applications/Gone.app/Contents/MacOS/Gone"
        ]
        let old = ProcessCPUReading(startedAt: 1, cpuNanoseconds: 9_000_000_000, sampledAt: 100)
        let before = paths.mapValues { _ in old }
        let increments: [Int32: UInt64] = [1: 700_000_000, 2: 660_000_000, 3: 900_000_000, 4: 630_000_000, 5: 610_000_000, 6: 6_000_000_000]
        var after = increments.mapValues { ProcessCPUReading(startedAt: 1, cpuNanoseconds: old.cpuNanoseconds + $0, sampledAt: 101) }
        after[6] = ProcessCPUReading(startedAt: 2, cpuNanoseconds: 20_000_000_000, sampledAt: 101)
        let ranked = CPUProcessSampler.rank(before: before, after: after, identify: { pid, _ in
            paths[pid].map { ProcessRanking.Identity(path: $0, processName: nil) }
        })
        #expect(ranked.map(\.name) == ["Example", "Other", "Less"])
        #expect(ranked.allSatisfy { $0.kind == .app })
        #expect(ranked.map(\.value) == [136, 90, 61])
        #expect(ProcessRanking.appPath(containing: "/tmp/not-a-bundle.app/bin/test") == nil)
    }

    @Test func cpuRankingShowsNamesLocallyAndOnlySharesAppNamesWhenEnabled() throws {
        let ranking = [CPUUsageEntry(name: "Example Editor", kind: .app, value: 183.2),
                       CPUUsageEntry(name: "private-worker", kind: .process, value: 121)]
        let alert = MonitorAlert.cpu(latest: 95, peak: 98, duration: 10, top: ranking)
        let local = alert.notification()
        #expect(local.contains("Example Editor 183%") && local.contains("private-worker（进程） 121%"))
        let redacted = alert.notification(includeAppNames: false, includeProcessNames: false)
        #expect(redacted.contains("应用 #1 183%") && redacted.contains("进程 #2 121%"))
        #expect(!redacted.contains("Example Editor") && !redacted.contains("private-worker"))
        let sharedContext = alert.notification(includeAppNames: true, includeProcessNames: false)
        #expect(sharedContext.contains("Example Editor") && !sharedContext.contains("private-worker"))
        func rows(share: Bool) throws -> [[String: Any]] {
            let json = try JSONSerialization.jsonObject(with: alert.payload(shareAppNames: share)) as? [String: Any]
            return try #require(json?["top_cpu"] as? [[String: Any]])
        }
        let anonymous = try rows(share: false)
        #expect(anonymous.count == 2 && anonymous.allSatisfy { Set($0.keys) == ["rank", "kind", "percent_of_one_logical_core"] })
        #expect(anonymous.first?["percent_of_one_logical_core"] as? Int == 183)
        let named = try rows(share: true)
        #expect(named.first?["app_name"] as? String == "Example Editor")
        #expect(named.last?["app_name"] == nil)
        let empty = MonitorAlert.cpu(latest: 95, peak: 98, duration: 10)
        #expect(empty.notification().contains("暂未获取到占用排行"))
        #expect(!empty.advicePrompt().contains("top_cpu"))
        let followup = alert.notification(agentAdvice: "先确认榜首任务是否仍需要。")
        #expect(followup.contains("Example Editor 183%") && followup.contains("Agent 建议：先确认榜首任务是否仍需要。"))
        #expect(!alert.advicePrompt().contains("Example Editor"))
        #expect(alert.advicePrompt(shareAppNames: true).contains("Example Editor"))
        let legacy = Data(#"{"cpuEnabled":true,"weatherEnabled":false,"piAdviceEnabled":true,"temperatureChange":6}"#.utf8)
        let options = try JSONDecoder().decode(MonitorOptions.self, from: legacy)
        #expect(options.cpuEnabled && options.piAdviceEnabled && options.shareCPUAppNames != true)
    }

    @Test func weatherForecastThresholdHorizonAndDedup() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        var r = WeatherRule()
        let f = try WeatherForecast.decode(Data(#"{"current":{"time":10000,"temperature_2m":20},"hourly":{"time":[13000,15200,16800,24400],"temperature_2m":[null,13,28,60]}}"#.utf8))
        #expect(r.evaluate(current: f.current, hourly: f.hourly, threshold: 6, now: now) == .weather(nowC: 20, forecastC: 28, minutesAhead: 114))
        #expect(r.evaluate(current: f.current, hourly: f.hourly, threshold: 6, now: now) == .weather(nowC: 20, forecastC: 13, minutesAhead: 87))
        #expect(r.evaluate(current: f.current, hourly: f.hourly, threshold: 6, now: now) == nil)
        #expect(r.evaluate(current: f.current, hourly: f.hourly, threshold: 6, now: now.addingTimeInterval(3610)) == nil)
        #expect(WeatherLocation(latitude: 92, longitude: 100) == nil)
    }
    @Test func monitorsOptInAndAdvicePayloadOnlyContainsMetrics() throws {
        let options = MonitorOptions()
        #expect(!options.cpuEnabled && !options.weatherEnabled && !options.piAdviceEnabled)
        let json = try #require(try JSONSerialization.jsonObject(with: MonitorAlert.weather(nowC: 22, forecastC: 14, minutesAhead: 80).payload()) as? [String: Any])
        #expect(Set(json.keys) == ["type", "current_c", "forecast_c", "minutes_ahead"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var c = try Configuration.prepare(at: root); c.piPath = "/bin/sh"; c.loadPiExtensions = true
        let args = try #require(try c.launch(root: root, isolatedAdvice: true).arguments)
        #expect(args.contains("--no-session") && args.contains("--no-tools") && args.contains("--no-extensions"))
        #expect(!args.contains("--continue") && !args.contains("--session-dir"))
    }
}
