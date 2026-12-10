import MonitoringFeature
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
        let json = try #require(try JSONSerialization.jsonObject(with: MonitorAlert.weather(nowC: 22, forecastC: 14, minutesAhead: 80).payload) as? [String: Any])
        #expect(Set(json.keys) == ["type", "current_c", "forecast_c", "minutes_ahead"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var c = try Configuration.prepare(at: root); c.piPath = "/bin/sh"; c.loadPiExtensions = true
        let args = try #require(try c.launch(root: root, isolatedAdvice: true).arguments)
        #expect(args.contains("--no-session") && args.contains("--no-tools") && args.contains("--no-extensions"))
        #expect(!args.contains("--continue") && !args.contains("--session-dir"))
    }
}
