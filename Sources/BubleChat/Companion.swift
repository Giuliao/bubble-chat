import AppKit
import Combine
import SwiftUI
import ChatCore

@MainActor final class Companion: ObservableObject {
    @Published var options: CompanionOptions { didSet { if options != oldValue { save(); refresh() } } }
    @Published private(set) var problem: String?
    private let file: URL, advisor: MonitorAdvisor, chat: ChatSession, show: (String) -> Void
    private let workspace = NSWorkspace.shared
    private var listeners = Set<AnyCancellable>(), pending: Task<Void, Never>?
    private var gate = CompanionGate(), generation = UUID(), running = false, sessionAvailable = true
    private var lastLine: String?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(chat: ChatSession, show: @escaping (String) -> Void) {
        self.chat = chat; self.show = show; file = chat.root.appendingPathComponent("companion.json")
        advisor = MonitorAdvisor(root: chat.root)
        options = ((try? JSONDecoder().decode(CompanionOptions.self, from: Data(contentsOf: file))) ?? CompanionOptions()).normalized
    }
    func start() { running = true; refresh() }
    func stop() { running = false; refresh() }
    private func cancelAutomatic() { pending?.cancel(); pending = nil; generation = UUID(); advisor.cancel() }
    private func refresh() {
        cancelAutomatic(); listeners.removeAll()
        guard running && options.enabled else { return }
        let center = workspace.notificationCenter
        center.publisher(for: NSWorkspace.didActivateApplicationNotification).receive(on: DispatchQueue.main).sink { [weak self] n in
            guard let self else { return }
            self.cancelAutomatic()
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self.consider(app)
        }.store(in: &listeners)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.sessionAvailable = false; self?.cancelAutomatic() }.store(in: &listeners)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.sessionAvailable = true }.store(in: &listeners)
        }
        chat.$phase.dropFirst().sink { [weak self] phase in
            if phase != .ready && phase != .offline { self?.cancelAutomatic() }
        }.store(in: &listeners)
    }
    private func consider(_ app: NSRunningApplication) {
        guard sessionAvailable, let id = app.bundleIdentifier, let category = CompanionContext(bundleID: id),
              let delay = gate.proposal(now: now, options: options, roll: .random(in: 0..<1), jitter: .random(in: 0...1)) else { return }
        let token = generation, pid = app.processIdentifier
        pending = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            guard let self, !Task.isCancelled, self.canSpeak(token: token, pid: pid) else { return }
            let tone = self.options.humor
            if self.options.usePi {
                let accepted = self.advisor.request(prompt: CompanionSpeech.contextPrompt(category, humor: tone)) { [weak self] line in
                    guard let self, self.canSpeak(token: token, pid: pid) else { return }
                    self.emit(line.map { String($0.prefix(60)) } ?? self.local(category), automatic: true)
                }
                if accepted { return }
            }
            self.emit(self.local(category), automatic: true)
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
        show("陪伴：" + line)
    }
    func preview() { emit(local(.coding)) }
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
        SettingsCard("陪伴模式", symbol: "sparkles") {
            Toggle("偶尔根据应用切换聊一句", isOn: $companion.options.enabled)
            Text("只感知受支持应用的切换（浏览器、编辑器、文件管理和笔记）。不读页面、窗口标题、按键或输入框。切走后就取消还没说出口的话。")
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
            Toggle("使用 pi 生成（发送应用类别）", isOn: $companion.options.usePi)
            Text("开启陪伴后默认由 pi 生成，失败时回退到本地短句。只发送应用类别和幽默度，不发送应用名、聊天历史或正在输入的文字。关闭这个选项可仅用本地短句。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if let problem = companion.problem { Text(problem).foregroundStyle(.orange) }
                Spacer(); Button("预览一句（本地）") { companion.preview() }
            }
        }
    }
}
