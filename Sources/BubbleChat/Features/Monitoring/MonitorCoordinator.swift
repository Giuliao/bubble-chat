import MonitoringFeature
import AppKit
import Combine
import ChatCore

@MainActor final class MonitorCoordinator: ObservableObject {
    @Published var options: MonitorOptions { didSet { if oldValue != options { save(); configure(from: oldValue) } } }
    @Published private(set) var cpuStatus = "未启用"
    @Published private(set) var weatherStatus = "未启用"
    @Published private(set) var memoryStatus = "未启用"
    private let memoryAdvisor: BackgroundAgent
    private var memoryTask: Task<Void, Never>?
    @Published private(set) var configError: String?
    // Third argument is the richer local presentation, not main-conversation context.
    private let file: URL, advisor: BackgroundAgent, show: (String, String, String?) -> Void
    let disk: DiskSpaceMonitor
    private let log: DiagnosticLog
    private var cpuState: String?
    private var cpuTimer: Timer?, cpuRanking: Task<Void, Never>?, weatherTask: Task<Void, Never>?
    private var notifications = Set<AnyCancellable>()
    private var weatherGeneration = UUID()
    private var lastCPU: (CPUReading, TimeInterval)?, cpu = CPURule(), weather = WeatherRule()
    private var active = false
    private var suspended = false
    init(chat: ChatSession, log: DiagnosticLog, diskService: DiskCleanupService = DiskCleanupService(), diskAlert: @escaping (String) -> Void = { _ in },
         show: @escaping (String, String, String?) -> Void) {
        let diskAdvisor = chat.backgroundAgent(timeout: 60, output: .structured)
        disk = DiskSpaceMonitor(service: diskService, ask: { prompt in
            #if BUBBLE_UI_TEST_HOST
            if ProcessInfo.processInfo.arguments.contains("--test-disk-review") {
                return prompt.contains("用户决定：") ? #"{"reply":"只清理示例日志","delete":[1]}"# : #"{"summary":"分析了示例日志","groups":[{"title":"示例日志","reason":"仅在无需排错时清理","recommendation":"review","files":[1]}]}"#
            }
            #endif
            return try await withCheckedThrowingContinuation { continuation in
                let accepted = diskAdvisor.request(prompt: prompt, notifyOnCancel: true) { text in
                    if let text { continuation.resume(returning: text) }
                    else { continuation.resume(throwing: CocoaError(.coderInvalidValue)) }
                }
                if !accepted { continuation.resume(throwing: CocoaError(.featureUnsupported)) }
            }
        }, cancelAI: { diskAdvisor.cancel() }, alert: diskAlert)
        memoryAdvisor = chat.backgroundAgent()
        file = chat.root.appendingPathComponent("monitors.json"); advisor = chat.backgroundAgent(); self.show = show; self.log = log
        options = (try? JSONDecoder().decode(MonitorOptions.self, from: Data(contentsOf: file))) ?? MonitorOptions()
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.willSleepNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }
            self.suspended = true; self.lastCPU = nil; self.cpu = CPURule()
            self.cancelCPURanking(); self.stopMemory(); self.stopWeather(); self.disk.stop(); self.advisor.cancel()
        }.store(in: &notifications)
        center.publisher(for: NSWorkspace.didWakeNotification).receive(on: DispatchQueue.main).sink { [weak self] _ in
            guard let self else { return }; self.suspended = false; self.lastCPU = nil
            if self.active { self.startMemory(); self.restartWeather(); self.disk.start(self.options.diskSettings) }
        }.store(in: &notifications)
    }
    func start() { active = true; startCPU(); startMemory(); restartWeather(); disk.start(options.diskSettings) }
    func stop() {
        active = false; cpuTimer?.invalidate(); cpuTimer = nil
        cancelCPURanking(); stopMemory(); stopWeather(); disk.stop(); advisor.cancel()
    }
    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(options).write(to: file, options: .atomic); configError = nil
        } catch { configError = "无法保存监控设置。" }
    }
    private func configure(from old: MonitorOptions) {
        guard active else { return }
        if !suspended, old.diskSettings != options.diskSettings { disk.start(options.diskSettings) }
        if old.cpuEnabled != options.cpuEnabled { startCPU() }
        if old.memorySettings.enabled != options.memorySettings.enabled { startMemory() }
        if !options.piAdviceEnabled || old.memorySettings.shareAppNames != options.memorySettings.shareAppNames { memoryAdvisor.cancel() }
        if old.weatherEnabled != options.weatherEnabled || old.location != options.location {
            if old.location != options.location { weather = WeatherRule() }; restartWeather()
        }
        if !options.piAdviceEnabled || old.cpuEnabled != options.cpuEnabled || old.weatherEnabled != options.weatherEnabled ||
            old.location != options.location || old.shareCPUAppNames != options.shareCPUAppNames { advisor.cancel() }
    }
    func emit(_ alert: MonitorAlert, id: String = UUID().uuidString) {
        let sharesNames: Bool, isRanked: Bool, agent: BackgroundAgent
        switch alert {
        case .cpu: sharesNames = options.piAdviceEnabled && options.shareCPUAppNames == true; isRanked = true; agent = advisor
        case .memory: sharesNames = options.piAdviceEnabled && options.memorySettings.shareAppNames; isRanked = true; agent = memoryAdvisor
        case .weather: sharesNames = false; isRanked = false; agent = advisor
        }
        func present(_ trace: String, advice: String? = nil) {
            let context = alert.notification(includeAppNames: sharesNames, includeProcessNames: false, agentAdvice: advice)
            show(context, trace, isRanked ? alert.notification(agentAdvice: advice) : nil)
        }
        present(id)
        guard options.piAdviceEnabled else { return }
        let adviceID = UUID().uuidString
        log.note("monitor id=\(id) advice_id=\(adviceID) requesting_agent")
        agent.request(prompt: alert.advicePrompt(shareAppNames: sharesNames), trace: { [log] status in
            log.note("agent source=monitor id=\(adviceID) \(status)")
        }) { text in
            if let text { present(adviceID, advice: text) }
        }
    }
    private func cancelCPURanking() { cpuRanking?.cancel(); cpuRanking = nil }

    private func collectRanking(for alert: MonitorAlert) {
        guard case let .cpu(latest, peak, duration, _) = alert else { return }
        let id = UUID().uuidString
        log.note("monitor kind=cpu id=\(id) threshold_triggered agent_advice=\(options.piAdviceEnabled)")
        cancelCPURanking()
        cpuRanking = Task { [weak self] in
            let ranking = await CPUProcessSampler.top()
            guard !Task.isCancelled, let self, self.active, !self.suspended, self.options.cpuEnabled else { return }
            self.cpuRanking = nil
            self.log.note("monitor kind=cpu id=\(id) ranking=\(ranking.isEmpty ? "unavailable" : "sampled")")
            self.emit(.cpu(latest: latest, peak: peak, duration: duration, top: ranking), id: id)
        }
    }
    private func startCPU() {
        cpuTimer?.invalidate(); cpuTimer = nil; lastCPU = nil; cpu = CPURule()
        cancelCPURanking()
        cpuState = nil
        guard options.cpuEnabled else { cpuStatus = "未启用"; traceCPU("disabled"); return }
        cpuStatus = "正在采样…"; traceCPU("sampling"); sampleCPU()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sampleCPU() } }
        timer.tolerance = 0.1; cpuTimer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    private func traceCPU(_ state: String) {
        guard state != cpuState else { return }
        cpuState = state; log.note("cpu \(state)")
    }
    private func sampleCPU() {
        guard !suspended else { return }
        guard let reading = HostCPU.read() else {
            lastCPU = nil; _ = cpu.observe(percent: nil, interval: 0); cpuStatus = "无法读取 CPU"; traceCPU("read_failed"); return
        }
        let now = ProcessInfo.processInfo.systemUptime
        defer { lastCPU = (reading, now) }
        guard let (previous, t) = lastCPU else { return }
        let value = reading.usage(since: previous)
        cpuStatus = value.map { "当前 \(Int($0.rounded()))%" } ?? "正在采样…"
        let interval = now - t
        if let alert = cpu.observe(percent: value, interval: interval) {
            traceCPU("alerted"); collectRanking(for: alert)
        } else if interval > 2.5 || value == nil {
            traceCPU("sample_gap")
        } else if let value {
            traceCPU(value > CPURule.threshold ? "above_threshold" : "at_or_below_threshold")
        }
    }
    private func stopMemory() {
        memoryTask?.cancel(); memoryTask = nil; memoryAdvisor.cancel()
    }
    private func startMemory() {
        stopMemory()
        guard options.memorySettings.enabled else { memoryStatus = "未启用"; return }
        guard active, !suspended else { return }
        memoryStatus = "正在采样…"
        memoryTask = Task { [weak self] in
            var rule = MemoryRule()
            while !Task.isCancelled {
                guard let self else { return }
                let reading = HostMemory.read()
                self.memoryStatus = reading.map { "当前 \($0.percent.formatted(.number.precision(.fractionLength(1))))%" } ?? "无法读取内存"
                if case let .memory(high, _) = rule.observe(reading) {
                    let ranking = await MemoryProcessSampler.top()
                    guard !Task.isCancelled, self.active, !self.suspended, self.options.memorySettings.enabled else { return }
                    self.emit(.memory(high, top: ranking))
                }
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            }
        }
    }
    private func stopWeather() { weatherGeneration = UUID(); weatherTask?.cancel(); weatherTask = nil }
    private func restartWeather() {
        stopWeather()
        guard options.weatherEnabled else { weatherStatus = "未启用"; log.note("weather disabled"); return }
        guard let location = options.location else { weatherStatus = "请先填写坐标"; log.note("weather missing_or_invalid_location"); return }
        guard !suspended else { log.note("weather suspended"); return }
        weatherStatus = "正在获取预报…"
        let generation = weatherGeneration
        weatherTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                self?.log.note("weather fetch_started")
                do {
                    let forecast = try await WeatherForecast.load(location)
                    guard !Task.isCancelled, let self, self.weatherGeneration == generation else { return }
                    failures = 0; let now = Date()
                    self.weatherStatus = "已更新 · \(forecast.current.celsius.formatted(.number.precision(.fractionLength(1))))°C"
                    let threshold = min(20, max(2, self.options.temperatureChange))
                    self.log.note("weather fetch_succeeded")
                    if let alert = self.weather.evaluate(current: forecast.current, hourly: forecast.hourly, threshold: threshold, now: now) {
                        let id = UUID().uuidString
                        self.log.note("monitor kind=weather id=\(id) threshold_triggered agent_advice=\(self.options.piAdviceEnabled)")
                        self.emit(alert, id: id)
                    }
                    else { self.log.note("weather no_new_alert") }
                } catch {
                    guard !Task.isCancelled, let self, self.weatherGeneration == generation else { return }
                    failures = min(3, failures + 1); self.weatherStatus = "天气请求失败，将自动重试"
                    let reason = error is URLError ? "network" : (error is DecodingError ? "decode" : "response")
                    self.log.note("weather fetch_failed reason=\(reason) retry_seconds=\(min(3600, 900 * (1 << failures)))")
                }
                let interval = failures == 0 ? 900 : min(3600, 900 * (1 << failures))
                do { try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000) } catch { return }
            }
        }
    }
}
