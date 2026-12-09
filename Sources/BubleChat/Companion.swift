import AppKit
import Combine
import SwiftUI
import ChatCore

@MainActor final class Companion: ObservableObject {
    @Published var options: CompanionOptions {
        didSet {
            guard options != oldValue else { return }
            save()
            if options.enabled != oldValue.enabled { refresh() } else { cancelAutomatic("settings_changed"); logOptions() }
        }
    }
    @Published private(set) var problem: String?
    private let file: URL, advisor: MonitorAdvisor, chat: ChatSession, show: (String, String) -> Void, showPreview: (String, String) -> Void
    private let log: DiagnosticLog
    private lazy var diagnosticAdvisor = MonitorAdvisor(root: chat.root)
    private let workspace = NSWorkspace.shared
    private var attempt: String?
    private var listeners = Set<AnyCancellable>(), pending: Task<Void, Never>?
    private lazy var focusEvents = FocusedWindowEvents { [weak self] pid in
        guard let self, self.sessionAvailable, ForegroundTitleReader.authorized,
              let app = self.workspace.frontmostApplication, app.processIdentifier == pid else { return }
        self.cancelAutomatic("window_changed")
        self.consider(app, event: .windowFocused)
    }
    private var gate = CompanionGate(), generation = UUID(), running = false
    private var suspensions = Set<Notification.Name>()
    private var sessionAvailable: Bool { suspensions.isEmpty }
    private var lastLine: String?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(chat: ChatSession, log: DiagnosticLog, show: @escaping (String, String) -> Void, preview: @escaping (String, String) -> Void) {
        self.chat = chat; self.log = log; self.show = show; self.showPreview = preview
        file = chat.root.appendingPathComponent("companion.json")
        advisor = MonitorAdvisor(root: chat.root)
        options = ((try? JSONDecoder().decode(CompanionOptions.self, from: Data(contentsOf: file))) ?? CompanionOptions()).normalized
    }
    func start() { running = true; refresh() }
    func stop() { running = false; refresh(); diagnosticAdvisor.cancel() }
    private func logOptions() {
        log.note("companion settings enabled=\(options.enabled) pi=\(options.usePi) probability_percent=\(Int((options.randomness * 100).rounded())) quiet_minutes=\(Int(options.quietMinutes)) title_opt_in=\(options.shareWindowTitle)")
    }
    private func cancelAutomatic(_ reason: String) {
        if let attempt { log.note("companion id=\(attempt) canceled reason=\(reason) stage=\(advisor.isBusy ? "pi" : "wait_or_context")") }
        attempt = nil
        pending?.cancel(); pending = nil; generation = UUID(); advisor.cancel()
    }
    private var chatAvailable: Bool { chat.phase == .ready || chat.phase == .offline }
    private func refresh() {
        cancelAutomatic(running ? "settings_changed" : "app_stopping"); listeners.removeAll(); focusEvents.stop()
        logOptions()
        guard running && options.enabled else { return }
        log.note("companion app_activation_listener_started")
        followForeground()
        let center = workspace.notificationCenter
        center.publisher(for: NSWorkspace.didActivateApplicationNotification).receive(on: DispatchQueue.main).sink { [weak self] n in
            guard let self else { return }
            self.cancelAutomatic("app_changed")
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self.followForeground(app)
            if let app { self.consider(app, event: .applicationActivated) }
            else { self.log.note("companion event=app_activation ignored=no_app") }
        }.store(in: &listeners)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self else { return }; self.suspensions.insert(name); self.cancelAutomatic("session_suspended"); self.focusEvents.stop()
                self.log.note("companion session_suspended")
            }.store(in: &listeners)
        }
        for (name, inverse) in [(NSWorkspace.didWakeNotification, NSWorkspace.willSleepNotification),
                                (NSWorkspace.screensDidWakeNotification, NSWorkspace.screensDidSleepNotification),
                                (NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.sessionDidResignActiveNotification)] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.suspensions.remove(inverse); self?.followForeground() }.store(in: &listeners)
        }
        chat.$phase.dropFirst().sink { [weak self] phase in
            if phase != .ready && phase != .offline { self?.cancelAutomatic("chat_busy") }
        }.store(in: &listeners)
    }
    private func followForeground(_ suggested: NSRunningApplication? = nil) {
        let app = suggested ?? workspace.frontmostApplication
        guard running, options.enabled, sessionAvailable, let app,
              let id = app.bundleIdentifier, CompanionContext(bundleID: id) != nil else {
            focusEvents.stop(); return
        }
        let status = focusEvents.follow(app.processIdentifier)
        if status != "already_subscribed" { log.note("companion ax=\(status)") }
    }
    private func consider(_ app: NSRunningApplication, event: CompanionEvent) {
        let signal = event == .applicationActivated ? "app_activation" : "window_focus"
        guard sessionAvailable else { log.note("companion event=\(signal) ignored=session_suspended"); return }
        guard let id = app.bundleIdentifier, let category = CompanionContext(bundleID: id) else {
            log.note("companion event=\(signal) ignored=unsupported_app"); return
        }
        let source = "companion event=\(signal) category=\(category.rawValue)"
        guard chatAvailable else { log.note("\(source) ignored=chat_busy"); return }
        let delay: TimeInterval
        switch gate.decision(now: now, options: options, roll: .random(in: 0..<1), jitter: .random(in: 0...1)) {
        case .disabled: log.note("\(source) ignored=disabled"); return
        case .cooldown: log.note("\(source) ignored=cooldown"); return
        case .sampledOut: log.note("\(source) ignored=random_draw"); return
        case let .scheduled(wait): delay = wait
        }
        let token = generation, pid = app.processIdentifier, trace = UUID().uuidString
        attempt = trace
        log.note("\(source) id=\(trace) scheduled delay_seconds=\(Int(delay.rounded()))")
        pending = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            guard let self, self.checkCurrent(token: token, pid: pid, trace: trace) else { return }
            let tone = self.options.humor
            guard self.options.usePi else {
                self.log.note("companion id=\(trace) local_reply")
                self.finishAttempt(); self.emit(self.local(category), trace: trace); return
            }
            var title: String?
            if self.options.sendsTitle(for: id) {
                title = await ForegroundTitleReader.title(pid: pid)
                guard self.checkCurrent(token: token, pid: pid, trace: trace) else { return }
            }
            self.gate.record(at: self.now)
            self.log.note("companion id=\(trace) requesting_pi title_read=\(title != nil)")
            let accepted = self.advisor.request(prompt: CompanionSpeech.contextPrompt(category, humor: tone, title: title, event: event), trace: { [log = self.log] status in
                log.note("pi source=companion id=\(trace) \(status)")
            }) { [weak self] text in
                guard let self, self.checkCurrent(token: token, pid: pid, trace: trace) else { return }
                self.finishAttempt()
                guard let text else { return }
                switch CompanionSpeech.classify(text) {
                case .skip: self.log.note("companion id=\(trace) model_skip")
                case .empty: self.log.note("companion id=\(trace) empty_after_filter")
                case let .line(line):
                    guard line != self.lastLine else { self.log.note("companion id=\(trace) duplicate_reply"); return }
                    self.emit(line, trace: trace)
                }
            }
            if !accepted { self.finishAttempt() }
        }
    }
    private func finishAttempt() { attempt = nil; pending = nil }
    private func checkCurrent(token: UUID, pid: pid_t, trace: String) -> Bool {
        guard generation == token else { return false } // already logged by cancelAutomatic
        guard canSpeak(token: token, pid: pid) else {
            log.note("companion id=\(trace) discarded=context_changed")
            finishAttempt(); return false
        }
        return true
    }
    private func canSpeak(token: UUID, pid: pid_t) -> Bool {
        running && options.enabled && sessionAvailable && generation == token && workspace.frontmostApplication?.processIdentifier == pid
            && (chat.phase == .ready || chat.phase == .offline)
    }
    private func local(_ context: CompanionContext) -> String {
        let n = Int.random(in: 0...1)
        let line = CompanionSpeech.local(context, humor: options.humor, variant: n)
        return line == lastLine ? CompanionSpeech.local(context, humor: options.humor, variant: 1 - n) : line
    }
    private func emit(_ line: String, trace: String) {
        gate.record(at: now); lastLine = line
        log.note("companion id=\(trace) delivering")
        show(line, trace)
    }
    func preview() {
        let trace = UUID().uuidString
        log.note("self_test id=\(trace) local_bubble")
        showPreview(local(.coding), trace)
    }
    func testPi() {
        guard !diagnosticAdvisor.isBusy else { log.note("self_test pi_already_running"); return }
        let trace = UUID().uuidString
        log.note("self_test id=\(trace) requesting_pi")
        diagnosticAdvisor.request(prompt: "这是一次连接自检。请只回复：连接正常。", trace: { [log] status in
            log.note("pi source=self_test id=\(trace) \(status)")
        }) { [weak self] text in
            guard let self, text != nil else { return }
            self.showPreview("pi 已返回回复。", trace)
        }
    }
    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            try e.encode(options.normalized).write(to: file, options: .atomic); problem = nil
        } catch { problem = "陪伴设置未能保存。" }
    }
}

struct CompanionSettings: View {
    @ObservedObject var companion: Companion
    var body: some View {
        SettingsCard("随口聊", symbol: "sparkles") {
            Toggle("偶尔说一句", isOn: $companion.options.enabled)
            Text("自动跟随受支持的前台应用。授予辅助功能权限后，也能感知同一个应用内的窗口切换，无需逐个选择应用。不读取网页正文、按键或输入框。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            LabeledContent("幽默度") {
                Slider(value: $companion.options.humor, in: 0...4, step: 1).accessibilityLabel("幽默度")
                Text("\(Int(companion.options.humor)) / 4").monospacedDigit().frame(width: 52)
            }
            LabeledContent("随机性") {
                Slider(value: $companion.options.randomness, in: 0...1, step: 0.05).accessibilityLabel("触发概率")
                Text("\(Int((companion.options.randomness * 100).rounded()))%").monospacedDigit().frame(width: 52)
            }
            LabeledContent("最短静默") {
                Slider(value: $companion.options.quietMinutes, in: 2...30, step: 1).accessibilityLabel("最短静默分钟")
                Text("\(Int(companion.options.quietMinutes)) 分钟").monospacedDigit().frame(width: 62)
            }
            Text("符合条件的切换按概率抽样，随机等 12–60 秒。等待期间切换或开始聊天则取消；不会定时截屏，也不会一直说话。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("由 pi 生成（默认）", isOn: $companion.options.usePi)
            Text("默认只发事件类型、应用类别和幽默度；pi 不可用或没什么合适的话时保持安静。")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Button("检查或请求辅助功能权限") { ForegroundTitleReader.requestAuthorization() }
            Toggle("也把窗口标题发送给 pi", isOn: $companion.options.shareWindowTitle)
                .disabled(!companion.options.enabled || !companion.options.usePi)
            if companion.options.shareWindowTitle {
                Text("仅在抽中后读取受支持应用的标题，可能包含文件名；过滤无法识别所有私密标题。浏览器标题不读取。未授权时不会读取标题。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("想讨论一段文字？选中文字后，在原应用的「服务」菜单中选「用 Buble Chat 讨论选中文字」，确认后才发送。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if let problem = companion.problem { Text(problem).foregroundStyle(.orange) }
                Spacer(); Button("预览一句（本地）") { companion.preview() }
            }
        }
    }
}
