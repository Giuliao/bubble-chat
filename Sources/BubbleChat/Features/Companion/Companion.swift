import CompanionFeature
import AppKit
import Combine
import SwiftUI
import ChatCore

@MainActor final class Companion: ObservableObject {
    @Published var options: CompanionOptions {
        didSet {
            guard options != oldValue else { return }
            save()
            cancelAutomatic("settings_changed")
            if options.enabled != oldValue.enabled || options.learnHabits != oldValue.learnHabits {
                activity = CompanionActivity()
                flushHabits()
                if options.enabled && options.learnHabits { loadHabitsIfNeeded() }
            }
            if options.enabled != oldValue.enabled {
                followForeground()
                if options.enabled { requestAccessibilityIfNeeded() }
            }
            logOptions()
        }
    }
    @Published private(set) var problem: String?
    @Published private(set) var accessibilityGranted = false
    private let file: URL, advisor: BackgroundAgent, chat: ChatSession, show: (String, String) -> Void, showPreview: (String, String) -> Void
    private let log: DiagnosticLog
    private let habitsFile: URL, budgetFile: URL
    private var activity = CompanionActivity(), habits = CompanionHabits()
    private var budget = CompanionBudget()
    private var habitsLoaded = false, habitsDirty = false, habitsWrite: DispatchWorkItem?
    private var contextRevision = UUID()
    private lazy var diagnosticAdvisor = chat.backgroundAgent()
    private let workspace = NSWorkspace.shared
    private var attempt: String?
    private var listeners = Set<AnyCancellable>(), pending: Task<Void, Never>?
    private lazy var focusEvents = FocusedWindowEvents { [weak self] pid in
        guard let self, self.sessionAvailable, ForegroundTitleReader.authorized,
              let app = self.workspace.frontmostApplication, app.processIdentifier == pid else { return }
        self.consider(app, event: .windowFocused)
    }
    private var gate = CompanionGate(), generation = UUID(), running = false
    /// Last app that actually carried context. A detour through the menu bar or our own panel
    /// must not make the pending attempt look like the user left.
    private var lastContext: (app: NSRunningApplication, category: CompanionContext, at: TimeInterval)?
    private var suspensions = Set<Notification.Name>()
    private var sessionAvailable: Bool { suspensions.isEmpty }
    private var recentLines: [String] = []
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(chat: ChatSession, log: DiagnosticLog, show: @escaping (String, String) -> Void, preview: @escaping (String, String) -> Void) {
        self.chat = chat; self.log = log; self.show = show; self.showPreview = preview
        file = chat.root.appendingPathComponent("companion.json")
        habitsFile = chat.root.appendingPathComponent("companion-habits.json")
        budgetFile = chat.root.appendingPathComponent("companion-budget.json")
        advisor = chat.backgroundAgent()
        options = ((try? JSONDecoder().decode(CompanionOptions.self, from: Data(contentsOf: file))) ?? CompanionOptions()).normalized
        budget = (try? JSONDecoder().decode(CompanionBudget.self, from: Data(contentsOf: budgetFile))) ?? CompanionBudget()
    }
    func start() {
        running = true
        if options.enabled && options.learnHabits { loadHabitsIfNeeded() }
        subscribe()
        DispatchQueue.main.async { [weak self] in self?.requestAccessibilityIfNeeded() }
    }

    func refreshAccessibility() {
        let granted = ForegroundTitleReader.authorized
        guard granted != accessibilityGranted else { return }
        accessibilityGranted = granted
        if granted { _ = AccessibilityOnboarding.startup(root: chat.root, trusted: true) }
        followForeground()
    }

    private func requestAccessibilityIfNeeded() {
        guard running, options.enabled else { return }
        refreshAccessibility()
        let decision = AccessibilityOnboarding.startup(root: chat.root, trusted: accessibilityGranted)
        log.note("companion accessibility_onboarding=\(decision.rawValue)")
        if decision == .requestOnce { ForegroundTitleReader.requestAuthorization() }
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    func stop() {
        running = false; cancelAutomatic("app_stopping"); listeners.removeAll(); focusEvents.stop()
        flushHabits(); diagnosticAdvisor.cancel()
    }
    private func logOptions() {
        log.note("companion settings enabled=\(options.enabled) agent_enabled=\(options.usePi) probability_percent=\(Int((options.randomness * 100).rounded())) quiet_minutes=\(Int(options.quietMinutes)) title_opt_in=\(options.shareWindowTitle) learn_habits=\(options.learnHabits)")
    }
    private func cancelAutomatic(_ reason: String) {
        if let attempt { log.note("companion id=\(attempt) canceled reason=\(reason) stage=\(advisor.isBusy ? "agent" : "wait_or_context")") }
        attempt = nil
        pending?.cancel(); pending = nil; generation = UUID(); advisor.cancel()
    }
    private var chatAvailable: Bool { chat.phase == .ready || chat.phase == .offline }
    private func subscribe() {
        logOptions()
        log.note("companion app_activation_listener_started")
        followForeground()
        let center = workspace.notificationCenter
        center.publisher(for: NSWorkspace.didActivateApplicationNotification).receive(on: DispatchQueue.main).sink { [weak self] n in
            guard let self, self.options.enabled, self.sessionAvailable else { return }
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let app { self.consider(app, event: .applicationActivated) }
            self.followForeground()
        }.store(in: &listeners)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self else { return }
                self.suspensions.insert(name); self.cancelAutomatic("session_suspended"); self.focusEvents.stop()
                self.activity = CompanionActivity(); self.flushHabits()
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
    private func category(_ app: NSRunningApplication) -> CompanionContext? {
        CompanionActivity.category(bundleID: app.bundleIdentifier, regular: app.activationPolicy == .regular,
                                   ownProcess: app.processIdentifier == ProcessInfo.processInfo.processIdentifier)
    }
    private func followForeground() {
        guard running, options.enabled, sessionAvailable, let app = workspace.frontmostApplication,
              category(app) != nil else { focusEvents.stop(); return }
        let status = focusEvents.follow(app.processIdentifier)
        if status != "already_subscribed" { log.note("companion ax=\(status)") }
    }
    private func consider(_ app: NSRunningApplication, event: CompanionEvent) {
        let signal = event == .applicationActivated ? "app_activation" : "window_focus"
        guard running, options.enabled, sessionAvailable else { return }
        let uptime = now
        guard let category = category(app) else {
            // A menu-bar detour or our own panel is not a reason to forget the context behind a
            // pending attempt; it just cannot contribute to it. Only real context apps reset.
            if CompanionActivity.breaksContext(bundleID: app.bundleIdentifier) {
                activity.breakSequence()
                cancelAutomatic("excluded_foreground")
            }
            log.note("companion event=\(signal) ignored=excluded_app")
            return
        }
        let date = Date()
        let previousHabits = habits
        guard activity.observe(category, event: event, process: app.processIdentifier, uptime: uptime, date: date,
                               habits: &habits, learn: options.learnHabits) else { return }
        lastContext = (app, category, uptime)
        contextRevision = UUID()
        if previousHabits != habits { scheduleHabitsWrite() }
        let source = "companion event=\(signal) category=\(category.rawValue)"
        guard chatAvailable else { log.note("\(source) ignored=chat_busy"); return }
        guard options.usePi else { log.note("\(source) ignored=agent_disabled"); return }
        if let attempt {
            log.note("\(source) id=\(attempt) context_updated stage=\(advisor.isBusy ? "agent" : "wait_or_context")")
            return
        }
        switch budget.limit(options) {
        case .spent: log.note("\(source) ignored=budget_spent"); return
        case .paced: log.note("\(source) ignored=budget_paced"); return
        case .allowed: break
        }
        let delay: TimeInterval
        switch gate.decision(now: now, options: options, roll: .random(in: 0..<1), jitter: .random(in: 0...1),
                             allowance: budget.allowance(options)) {
        case .disabled: log.note("\(source) ignored=disabled"); return
        case .cooldown: log.note("\(source) ignored=cooldown"); return
        case .sampledOut: log.note("\(source) ignored=random_draw"); return
        case let .scheduled(wait): delay = wait
        }
        let token = generation, trace = UUID().uuidString
        attempt = trace
        log.note("\(source) id=\(trace) scheduled delay_seconds=\(Int(delay.rounded()))")
        pending = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            guard let self, let foreground = self.currentForeground(token: token, trace: trace) else { return }
            var title: String?
            if self.options.usePi, let id = foreground.app.bundleIdentifier, self.options.sendsTitle(for: id) {
                let revision = self.contextRevision
                title = await ForegroundTitleReader.title(pid: foreground.app.processIdentifier)
                guard let current = self.currentForeground(token: token, trace: trace) else { return }
                if current.app.processIdentifier != foreground.app.processIdentifier || self.contextRevision != revision { title = nil }
            }
            let recent = self.activity.snapshot(at: self.now)
            guard !recent.isEmpty else {
                self.log.note("companion id=\(trace) discarded=no_recent_context")
                self.finishAttempt(); return
            }
            guard let current = self.currentForeground(token: token, trace: trace) else { return }
            let cue = self.activity.cue(at: self.now, foreground: current.app.processIdentifier,
                                        hour: Calendar.current.component(.hour, from: Date()))
            let hasTitle = CompanionSpeech.hasUsableTitle(title)
            guard cue != nil || hasTitle else {
                self.log.note("companion id=\(trace) ignored=weak_context")
                self.finishAttempt(); return
            }
            let patterns = self.options.learnHabits ? self.habits.patterns(relatedTo: recent, at: Date()) : []
            let prompt = CompanionSpeech.activityPrompt(recent, habits: patterns, humor: self.options.humor, title: title, cue: cue)
            let requestRevision = self.contextRevision, requestPID = current.app.processIdentifier
            self.gate.record(at: self.now)
            self.budget.record(at: Date()); self.flushBudget()
            self.log.note("companion id=\(trace) requesting_agent signals=\(recent.count) patterns=\(patterns.count) cue=\(cue?.kind.rawValue ?? "title_only") title_included=\(hasTitle)")
            // A request that never got a reply (busy, not ready, cold-start timeout, backend
            // failure) did not interrupt anyone. Give its slot back so a slow backend cannot
            // spend the whole day's quota without ever saying anything.
            var failed = false
            let refund: () -> Void = { [weak self] in
                guard let self else { return }
                self.budget.refund(at: Date()); self.flushBudget()
                self.log.note("companion id=\(trace) budget_refunded")
            }
            let accepted = self.advisor.request(prompt: prompt, trace: { [log = self.log] status in
                log.note("agent source=companion id=\(trace) \(status)")
                if ["timeout", "background_failed", "background_unavailable", "backend_not_ready", "busy"].contains(status) { failed = true }
            }, notifyOnCancel: true) { [weak self] text in
                guard let self, let current = self.currentForeground(token: token, trace: trace) else { return }
                self.finishAttempt()
                guard let text else {
                    if failed { refund() }
                    return
                }
                if hasTitle, self.contextRevision != requestRevision || current.app.processIdentifier != requestPID {
                    self.log.note("companion id=\(trace) discarded=title_context_changed"); return
                }
                switch CompanionSpeech.review(text, recentLines: self.recentLines) {
                case .skip: self.log.note("companion id=\(trace) model_skip")
                case .empty: self.log.note("companion id=\(trace) empty_after_filter")
                case let .rejected(reason): self.log.note("companion id=\(trace) reply_filtered reason=\(reason.rawValue)")
                case let .line(line): self.emit(line, trace: trace)
                }
            }
            if !accepted {
                self.finishAttempt()
                refund()
            }
        }
    }
    private func finishAttempt() { attempt = nil; pending = nil }
    private func currentForeground(token: UUID, trace: String) -> (app: NSRunningApplication, category: CompanionContext)? {
        guard generation == token else { return nil } // already logged by cancelAutomatic
        guard running, options.enabled, sessionAvailable, chatAvailable else {
            log.note("companion id=\(trace) discarded=context_unavailable")
            finishAttempt(); return nil
        }
        if let app = workspace.frontmostApplication, let category = category(app) { return (app, category) }
        // A menu-bar click or our own panel briefly takes focus. The attempt belongs to the app the
        // user was actually in, so fall back to it instead of throwing the context away.
        guard let last = lastContext, now - last.at <= CompanionActivity.horizon,
              !CompanionActivity.breaksContext(bundleID: last.app.bundleIdentifier) else {
            log.note("companion id=\(trace) discarded=context_unavailable")
            finishAttempt(); return nil
        }
        log.note("companion id=\(trace) context_restored")
        return (last.app, last.category)
    }
    private func emit(_ line: String, trace: String) {
        gate.record(at: now)
        recentLines.append(line)
        if recentLines.count > 8 { recentLines.removeFirst() }
        log.note("companion id=\(trace) delivering")
        show(line, trace)
    }
    func preview() {
        let trace = UUID().uuidString
        log.note("self_test id=\(trace) local_bubble")
        showPreview("这是一条测试气泡，没有请求模型。", trace)
    }
    func testAgent() {
        guard !diagnosticAdvisor.isBusy else { log.note("self_test agent_already_running"); return }
        let trace = UUID().uuidString
        log.note("self_test id=\(trace) requesting_agent")
        diagnosticAdvisor.request(prompt: "这是一次连接自检。请只回复：连接正常。", trace: { [log] status in
            log.note("agent source=self_test id=\(trace) \(status)")
        }) { [weak self] text in
            guard let self, text != nil else { return }
            self.showPreview("\(self.diagnosticAdvisor.agentName) 已返回回复。", trace)
        }
    }
    private func loadHabitsIfNeeded() {
        guard !habitsLoaded else { return }
        habitsLoaded = true
        do {
            habits = try JSONDecoder().decode(CompanionHabits.self, from: Data(contentsOf: habitsFile))
            let previous = habits
            habits.prune(at: Date())
            if previous != habits { scheduleHabitsWrite() }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // No summary yet.
        } catch {
            log.note("companion habits_load_failed")
        }
    }
    private func scheduleHabitsWrite() {
        habitsDirty = true
        guard habitsWrite == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.flushHabits() }
        habitsWrite = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }
    private func flushHabits() {
        habitsWrite?.cancel(); habitsWrite = nil
        guard habitsDirty else { return }
        do {
            try FileManager.default.createDirectory(at: habitsFile.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let data = try JSONEncoder().encode(habits)
            try data.write(to: habitsFile, options: .atomic)
            habitsDirty = false
        } catch { log.note("companion habits_save_failed") }
    }
    /// Only a day counter and a tally, written when a request goes out.
    private func flushBudget() {
        do {
            try FileManager.default.createDirectory(at: budgetFile.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(budget).write(to: budgetFile, options: .atomic)
        } catch { log.note("companion budget_save_failed") }
    }
    func clearHabits() {
        cancelAutomatic("habits_cleared")
        activity = CompanionActivity(); habits = CompanionHabits()
        habitsWrite?.cancel(); habitsWrite = nil; habitsDirty = false; habitsLoaded = true
        do {
            do { try FileManager.default.removeItem(at: habitsFile) }
            catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile { }
            problem = nil
            log.note("companion habits_cleared")
        } catch {
            problem = "习惯摘要未能从磁盘清除。"
            log.note("companion habits_clear_failed")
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
            Text("自动串联常规前台应用的切换，无需逐个选择。授予辅助功能权限后，也能感知窗口焦点变化。不读页面正文、按键或输入框。")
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
            LabeledContent("每天最多") {
                Slider(value: Binding(get: { Double(companion.options.dailyLimit) },
                                      set: { companion.options.dailyLimit = Int($0) }),
                       in: 2...24, step: 1).accessibilityLabel("每天最多请求次数")
                Text("\(companion.options.dailyLimit) 次").monospacedDigit().frame(width: 52)
            }
            Text("抽中后随机等 12–30 秒，继续把常规应用切换串进同一段上下文，不重新抽签。开始手动聊天、休眠或进入密码管理类应用时取消；点菜单栏或打开本应用面板不算离开。随机性是每次切换的抽中概率，切换越频繁抽中越多；「每天最多」是实际发给模型的硬上限，按一天的时间进度逐步释放，用完当天就不再请求。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("允许当前 Agent 主动发起闲聊", isOn: $companion.options.usePi)
            Text("用行为线索找一个能接着聊的话题，而不是点评操作。线索不足就安静，关闭后不会用本地固定话术代替。新推送入当前会话后可以直接语音接话；旧消息仍可在「主动消息」里选中引用。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Toggle("学习常用应用类别的切换组合", isOn: $companion.options.learnHabits)
                Spacer()
                Button("清除习惯摘要") { companion.clearHabits() }
            }
            Text("本机只保存最近 7 天的类别组合计数，不保存操作流水；让当前 Agent 生成时，最多附两条与当前情境相关的重复组合。关闭后停止学习和使用，也可以随时清除旧摘要。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Label(companion.accessibilityGranted ? "辅助功能已授权" : "辅助功能未授权",
                      systemImage: companion.accessibilityGranted ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(.secondary)
                Spacer()
                if !companion.accessibilityGranted {
                    Button("申请辅助功能权限") { ForegroundTitleReader.requestAuthorization() }
                    Button("打开系统设置") { companion.openAccessibilitySettings() }
                }
            }
            .onAppear { companion.refreshAccessibility() }
            Toggle("也把窗口标题发送给当前 Agent", isOn: $companion.options.shareWindowTitle)
                .disabled(!companion.options.enabled || !companion.options.usePi)
            if companion.options.shareWindowTitle {
                Text("仅在抽中后读取受支持应用的标题，可能包含文件名；过滤无法识别所有私密标题。浏览器标题不读取。未授权时不会读取标题。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("想讨论一段文字？选中文字后，在原应用的「服务」菜单中选「用 Bubble Chat 讨论选中文字」，确认后才发送。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if let problem = companion.problem { Text(problem).foregroundStyle(.orange) }
                Spacer(); Button("预览气泡（本地）") { companion.preview() }
            }
        }
    }
}
