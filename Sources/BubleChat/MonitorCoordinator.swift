import AppKit
import Combine
import ChatCore

@MainActor final class MonitorCoordinator: ObservableObject {
    @Published var options: MonitorOptions { didSet { if oldValue != options { save(); configure(from: oldValue) } } }
    @Published private(set) var cpuStatus = "未启用"
    @Published private(set) var weatherStatus = "未启用"
    @Published private(set) var configError: String?
    private let file: URL, advisor: MonitorAdvisor, show: (String) -> Void
    private var cpuTimer: Timer?, weatherTask: Task<Void, Never>?, notifications = Set<AnyCancellable>()
    private var weatherGeneration = UUID()
    private var lastCPU: (CPUReading, TimeInterval)?, cpu = CPURule(), weather = WeatherRule()
    private var active = false
    private var suspended = false
    init(root: URL, show: @escaping (String) -> Void) {
        file = root.appendingPathComponent("monitors.json"); advisor = MonitorAdvisor(root: root); self.show = show
        options = (try? JSONDecoder().decode(MonitorOptions.self, from: Data(contentsOf: file))) ?? MonitorOptions()
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.willSleepNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }; self.suspended = true; self.lastCPU = nil; self.cpu = CPURule(); self.stopWeather(); self.advisor.cancel()
        }.store(in: &notifications)
        center.publisher(for: NSWorkspace.didWakeNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }; self.suspended = false; self.lastCPU = nil
            if self.active { self.restartWeather() }
        }.store(in: &notifications)
    }
    func start() { active = true; startCPU(); restartWeather() }
    func stop() { active = false; cpuTimer?.invalidate(); cpuTimer = nil; stopWeather(); advisor.cancel() }
    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(options).write(to: file, options: .atomic); configError = nil
        } catch { configError = "无法保存监控设置。" }
    }
    private func configure(from old: MonitorOptions) {
        guard active else { return }
        if old.cpuEnabled != options.cpuEnabled { startCPU() }
        if old.weatherEnabled != options.weatherEnabled || old.location != options.location {
            if old.location != options.location { weather = WeatherRule() }; restartWeather()
        }
        if !options.piAdviceEnabled || old.cpuEnabled != options.cpuEnabled || old.weatherEnabled != options.weatherEnabled || old.location != options.location { advisor.cancel() }
    }
    private func emit(_ alert: MonitorAlert) {
        show(alert.title + " " + alert.localAdvice)
        guard options.piAdviceEnabled else { return }
        advisor.request(alert) { [weak self] text in
            if let text { self?.show("Pi 建议：" + text) }
        }
    }
    private func startCPU() {
        cpuTimer?.invalidate(); cpuTimer = nil; lastCPU = nil; cpu = CPURule()
        guard options.cpuEnabled else { cpuStatus = "未启用"; return }
        cpuStatus = "正在采样…"; sampleCPU()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sampleCPU() } }
        timer.tolerance = 0.1; cpuTimer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    private func sampleCPU() {
        guard !suspended else { return }
        guard let reading = HostCPU.read() else {
            lastCPU = nil; _ = cpu.observe(percent: nil, interval: 0); cpuStatus = "无法读取 CPU"; return
        }
        let now = ProcessInfo.processInfo.systemUptime
        defer { lastCPU = (reading, now) }
        guard let (previous, t) = lastCPU else { return }
        let value = reading.usage(since: previous)
        cpuStatus = value.map { "当前 \(Int($0.rounded()))%" } ?? "正在采样…"
        if let alert = cpu.observe(percent: value, interval: now-t) { emit(alert) }
    }
    private func stopWeather() { weatherGeneration = UUID(); weatherTask?.cancel(); weatherTask = nil }
    private func restartWeather() {
        stopWeather()
        guard options.weatherEnabled else { weatherStatus = "未启用"; return }
        guard let location = options.location else { weatherStatus = "请先填写坐标"; return }
        guard !suspended else { return }
        weatherStatus = "正在获取预报…"
        let generation = weatherGeneration
        weatherTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                do {
                    let forecast = try await WeatherForecast.load(location)
                    guard !Task.isCancelled, let self, self.weatherGeneration == generation else { return }
                    failures = 0; let now = Date()
                    self.weatherStatus = "已更新 · \(forecast.current.celsius.formatted(.number.precision(.fractionLength(1))))°C"
                    let threshold = min(20, max(2, self.options.temperatureChange))
                    if let alert = self.weather.evaluate(current: forecast.current, hourly: forecast.hourly, threshold: threshold, now: now) { self.emit(alert) }
                } catch {
                    guard !Task.isCancelled, let self, self.weatherGeneration == generation else { return }
                    failures = min(3, failures + 1); self.weatherStatus = "天气请求失败，将自动重试"
                }
                let interval = failures == 0 ? 900 : min(3600, 900 * (1 << failures))
                do { try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000) } catch { return }
            }
        }
    }
}
