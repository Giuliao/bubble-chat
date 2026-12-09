import AppKit
import Combine
import SwiftUI
import ChatCore

@MainActor final class Companion: ObservableObject {
    @Published var options: CompanionOptions {
        didSet {
            guard options != oldValue else { return }
            save()
            if options.enabled != oldValue.enabled { refresh() } else { cancelAutomatic() }
        }
    }
    @Published private(set) var problem: String?
    private let file: URL, advisor: MonitorAdvisor, chat: ChatSession, show: (String) -> Void, showPreview: (String) -> Void
    private let workspace = NSWorkspace.shared
    private var listeners = Set<AnyCancellable>(), pending: Task<Void, Never>?
    private lazy var focusEvents = FocusedWindowEvents { [weak self] pid in
        guard let self, self.sessionAvailable, ForegroundTitleReader.authorized,
              let app = self.workspace.frontmostApplication, app.processIdentifier == pid else { return }
        self.cancelAutomatic()
        self.consider(app, event: .windowFocused)
    }
    private var gate = CompanionGate(), generation = UUID(), running = false
    private var suspensions = Set<Notification.Name>()
    private var sessionAvailable: Bool { suspensions.isEmpty }
    private var lastLine: String?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(chat: ChatSession, show: @escaping (String) -> Void, preview: @escaping (String) -> Void) {
        self.chat = chat; self.show = show; self.showPreview = preview
        file = chat.root.appendingPathComponent("companion.json")
        advisor = MonitorAdvisor(root: chat.root)
        options = ((try? JSONDecoder().decode(CompanionOptions.self, from: Data(contentsOf: file))) ?? CompanionOptions()).normalized
    }
    func start() { running = true; refresh() }
    func stop() { running = false; refresh() }
    private func cancelAutomatic() { pending?.cancel(); pending = nil; generation = UUID(); advisor.cancel() }
    private func refresh() {
        cancelAutomatic(); listeners.removeAll(); focusEvents.stop()
        guard running && options.enabled else { return }
        followForeground()
        let center = workspace.notificationCenter
        center.publisher(for: NSWorkspace.didActivateApplicationNotification).receive(on: DispatchQueue.main).sink { [weak self] n in
            guard let self else { return }
            self.cancelAutomatic()
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self.followForeground(app)
            if let app { self.consider(app, event: .applicationActivated) }
        }.store(in: &listeners)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self else { return }; self.suspensions.insert(name); self.cancelAutomatic(); self.focusEvents.stop()
            }.store(in: &listeners)
        }
        for (name, inverse) in [(NSWorkspace.didWakeNotification, NSWorkspace.willSleepNotification),
                                (NSWorkspace.screensDidWakeNotification, NSWorkspace.screensDidSleepNotification),
                                (NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.sessionDidResignActiveNotification)] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.suspensions.remove(inverse); self?.followForeground() }.store(in: &listeners)
        }
        chat.$phase.dropFirst().sink { [weak self] phase in
            if phase != .ready && phase != .offline { self?.cancelAutomatic() }
        }.store(in: &listeners)
    }
    private func followForeground(_ suggested: NSRunningApplication? = nil) {
        let app = suggested ?? workspace.frontmostApplication
        guard running, options.enabled, sessionAvailable, let app,
              let id = app.bundleIdentifier, CompanionContext(bundleID: id) != nil else {
            focusEvents.stop(); return
        }
        focusEvents.follow(app.processIdentifier)
    }
    private func consider(_ app: NSRunningApplication, event: CompanionEvent) {
        guard sessionAvailable, chat.phase == .ready || chat.phase == .offline,
              let id = app.bundleIdentifier, let category = CompanionContext(bundleID: id),
              let delay = gate.proposal(now: now, options: options, roll: .random(in: 0..<1), jitter: .random(in: 0...1)) else { return }
        let token = generation, pid = app.processIdentifier
        pending = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            guard let self, !Task.isCancelled, self.canSpeak(token: token, pid: pid) else { return }
            let tone = self.options.humor
            guard self.options.usePi else { self.emit(self.local(category), automatic: true); return }
            var title: String?
            if self.options.sendsTitle(for: id) {
                title = await ForegroundTitleReader.title(pid: pid)
                guard !Task.isCancelled, self.canSpeak(token: token, pid: pid) else { return }
            }
            // Charge the cooldown even when pi fails, skips, or we discard an obsolete response.
            self.gate.record(at: self.now)
            self.advisor.request(prompt: CompanionSpeech.contextPrompt(category, humor: tone, title: title, event: event)) { [weak self] text in
                guard let self, self.canSpeak(token: token, pid: pid),
                      let line = text.flatMap(CompanionSpeech.casualLine), line != self.lastLine else { return }
                self.emit(line, automatic: true)
            }
        }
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
    private func emit(_ line: String, automatic: Bool = false) {
        if automatic { gate.record(at: now); lastLine = line }
        show(line)
    }
    func preview() { showPreview(local(.coding)) }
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
