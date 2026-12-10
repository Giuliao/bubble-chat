import AppKit
import Combine
import ChatCore
import SwiftUI

@MainActor final class VoiceInput: ObservableObject {
    struct Options: Codable, Equatable {
        var enabled = false
        var preset = VoiceHotKeys.Preset.controlOptionShift
        var language = Language.mandarin
    }
    enum Language: String, CaseIterable, Codable, Identifiable {
        case mandarin = "zh-CN", english = "en-US"
        var id: Self { self }
        var title: String { self == .mandarin ? "普通话" : "英语（美国）" }
    }
    @Published var options: Options {
        didSet {
            guard options != oldValue else { return }
            reset()
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try JSONEncoder().encode(options).write(to: file, options: .atomic)
                problem = nil
            } catch { problem = "语音设置未能保存。" }
            if oldValue.enabled != options.enabled || oldValue.preset != options.preset { configureHotKeys() }
            if options.enabled && !oldValue.enabled { requestPermissions() }
            if !options.enabled && oldValue.enabled { cancelPermissionRequest() }
        }
    }
    @Published private(set) var shortcutStatus: String?
    @Published private(set) var problem: String?
    @Published private(set) var microphone = VoicePermission.pending
    @Published private(set) var speech = VoicePermission.pending
    @Published private(set) var requestingPermissions = false
    var permissionsReady: Bool { microphone == .allowed && speech == .allowed }
    var canRequestPermissions: Bool { VoiceRecognition.canRequest && VoiceRecognition.canPrompt }
    private let file: URL, chat: ChatSession, log: DiagnosticLog
    private let recognition = VoiceRecognition(), hud = VoiceHUD()
    private lazy var shortcuts = VoiceHotKeys { [weak self] action, pressed in self?.handle(action, pressed: pressed) }
    private var turn = VoiceTurn(), deadline: DispatchWorkItem?, auth: Task<Void, Never>?
    private var authorizationGeneration = UUID()
    private var offeredPermissionSetup = false
    private var observers = Set<AnyCancellable>()
    private var active = false
    private var confirmationHeld = false
    private var recordKeyHeld = false
    private var suspensions = Set<Notification.Name>()

    init(chat: ChatSession, log: DiagnosticLog) {
        self.chat = chat; self.log = log
        file = chat.root.appendingPathComponent("voice.json")
        options = (try? JSONDecoder().decode(Options.self, from: Data(contentsOf: file))) ?? Options()
    }
    func start() {
        active = true
        refreshPermissions()
        configureHotKeys()
        observers.insert(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.refreshPermissions() })
        let center = NSWorkspace.shared.notificationCenter
        let pairs: [(Notification.Name, Notification.Name)] = [
            (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
            (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
            (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)
        ]
        for (suspend, resume) in pairs {
            center.publisher(for: suspend).receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self else { return }
                self.suspensions.insert(suspend); self.reset(); self.cancelPermissionRequest()
                self.recordKeyHeld = false; self.confirmationHeld = false
            }.store(in: &observers)
            center.publisher(for: resume).receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.suspensions.remove(suspend)
            }.store(in: &observers)
        }
        chat.$phase.removeDuplicates().sink { [weak self] phase in
            // A manual message / session change cannot carry a pending voice draft into another turn.
            if phase == .connecting || phase == .generating || phase == .stopping || phase == .offline { self?.reset() }
        }.store(in: &observers)
    }
    func stop() { active = false; reset(); cancelPermissionRequest(); shortcuts.stop(); observers.removeAll() }

    func refreshPermissions() {
        microphone = VoiceRecognition.microphone; speech = VoiceRecognition.speech
    }
    func openPermissionSettings() {
        refreshPermissions()
        let pane = microphone == .allowed ? "Privacy_SpeechRecognition" : "Privacy_Microphone"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
    func visitSettings() {
        refreshPermissions()
        // Users upgrading with voice already enabled get the same onboarding once when opening this page.
        if options.enabled && !offeredPermissionSetup { requestPermissions() }
    }
    func requestPermissions() {
        guard active, options.enabled, auth == nil, suspensions.isEmpty else { return }
        refreshPermissions()
        guard !permissionsReady else { return }
        guard canRequestPermissions else { return }
        offeredPermissionSetup = true
        requestingPermissions = true
        let generation = authorizationGeneration
        log.note("voice permissions_requested microphone=\(microphone.rawValue) speech=\(speech.rawValue)")
        auth = Task { [weak self] in
            await VoiceRecognition.authorize { [weak self] in self?.refreshPermissions() }
            guard !Task.isCancelled, let self, self.authorizationGeneration == generation else { return }
            self.auth = nil; self.requestingPermissions = false; self.turn.reset()
            self.refreshPermissions()
            self.log.note("voice permissions_result microphone=\(self.microphone.rawValue) speech=\(self.speech.rawValue)")
        }
    }
    private func cancelPermissionRequest() {
        authorizationGeneration = UUID(); auth?.cancel(); auth = nil; requestingPermissions = false
    }
    private func configureHotKeys() {
        shortcuts.stop(); shortcutStatus = nil; confirmationHeld = false; recordKeyHeld = false
        guard active && options.enabled else { return }
        let code = shortcuts.register(options.preset)
        if code != 0 {
            shortcutStatus = "快捷键无法注册，可能已被占用。请尝试另一组。"
            log.note("voice shortcut_registration_failed code=\(code)")
        } else { log.note("voice shortcuts_registered") }
    }
    private func handle(_ action: VoiceHotKeys.Action, pressed: Bool) {
        guard active, options.enabled, suspensions.isEmpty else { return }
        switch (action, pressed) {
        case (.record, true):
            guard !recordKeyHeld else { return }
            recordKeyHeld = true
            press()
        case (.record, false):
            recordKeyHeld = false
            if turn.releaseRecord() { finish() }
            else if case let .preview(text) = turn.phase { preview(text) }
        case (.confirm, true):
            guard !confirmationHeld else { return }
            confirmationHeld = true
            confirm()
        case (.confirm, false): confirmationHeld = false
        case (.cancel, true):
            guard auth != nil || turn.phase != .idle else { return }
            cancelPermissionRequest(); abandon(); notice("已取消", "没有发送任何文字。", symbol: "xmark.circle")
        default: break
        }
    }
    private func press() {
        guard auth == nil else { return }
        if !VoiceRecognition.authorized {
            refreshPermissions()
            if canRequestPermissions {
                notice("语音权限", "授权后需重新按住录音键。", symbol: "mic")
                requestPermissions()
            } else { failure(.permission) }
            return
        }
        guard turn.pressRecord() else { return }
        stopDeadline(); hud.hide()
        guard chat.phase == .ready else {
            abandon()
            if chat.phase == .offline { chat.connect() }
            notice("暂时不能录音", "请等 pi 就绪后再按住说话。", symbol: "exclamationmark.circle")
            return
        }
        // A short tap should not open the microphone. This delay runs only during a key hold.
        after(0.18) { [weak self] in self?.startRecording() }
    }
    private func startRecording() {
        guard turn.startRecording() else { return }
        do {
            try recognition.start(locale: Locale(identifier: options.language.rawValue), level: { [weak self] value in
                self?.hud.updateLevel(value)
            }) { [weak self] result in
                self?.completed(result)
            }
        } catch { failure(error as? VoiceRecognition.Failure ?? .recognition); return }
        log.note("voice recording_started")
        hud.showRecording()
        after(40) { [weak self] in
            guard let self, self.turn.finishRecording() else { return }
            self.finish()
        }
    }
    private func finish() {
        recognition.finishRecording()
        hud.show("正在转写", "音频只在本机处理。", symbol: "text.bubble")
        after(8) { [weak self] in self?.failure(.recognition) }
    }
    private func completed(_ result: Result<String, VoiceRecognition.Failure>) {
        stopDeadline()
        switch result {
        case let .failure(error): failure(error)
        case let .success(text):
            switch turn.complete(text) {
            case .ignored: break
            case .empty: notice("没有识别到文字", "请重新按住录音键。", symbol: "mic.slash")
            case .tooLong: notice("语音草稿过长", "请缩短后重录；不会截断或发送。", symbol: "exclamationmark.circle")
            case let .ready(draft): log.note("voice draft_ready"); preview(draft)
            }
        }
    }
    private func preview(_ draft: String) {
        let chord = options.preset.title
        let instructions = turn.held ? "先松开录音键，再确认发送。" : "\(chord)↩ 发送 · \(chord)⌫ 取消 · 按住 \(chord)R 重录"
        hud.show("转写预览 · 尚未发送", draft + "\n\n" + instructions, symbol: "text.bubble")
        after(30) { [weak self] in self?.abandon() }
    }
    private func confirm() {
        guard let candidate = turn.confirmedCandidate else { return }
        guard chat.phase == .ready else { return }
        abandon()
        if chat.send(candidate) {
            log.note("voice draft_sent")
            notice("已发送", "回复会在桌面冒泡。", symbol: "checkmark.circle", seconds: 1.8)
        } else { notice("未发送", "pi 当前无法接收消息，请稍后重录。", symbol: "exclamationmark.circle") }
    }
    private func failure(_ reason: VoiceRecognition.Failure) {
        log.note("voice failed reason=\(reason.rawValue)")
        abandon()
        let text: String
        switch reason {
        case .permission: text = "请使用打包后的 App，并在「系统设置 → 隐私与安全性」允许麦克风和语音识别。"
        case .unsupported: text = "当前语言不支持本机识别。可在语音设置切换语言，或改用系统听写。"
        case .unavailable: text = "本机语音识别暂不可用，没有切换到联网识别。"
        case .microphone: text = "无法启动麦克风，请检查系统的声音输入。"
        case .recognition: text = "没有得到完整转写，请重新录一段。"
        }
        notice("语音输入不可用", text, symbol: "exclamationmark.circle")
    }
    private func stopDeadline() { deadline?.cancel(); deadline = nil }
    private func after(_ seconds: Double, _ run: @escaping () -> Void) {
        stopDeadline()
        let work = DispatchWorkItem(block: run)
        deadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    private func notice(_ title: String, _ detail: String, symbol: String, seconds: Double = 6) {
        hud.show(title, detail, symbol: symbol)
        after(seconds) { [weak self] in self?.hud.hide() }
    }
    private func abandon() {
        stopDeadline(); recognition.cancel(); turn.discard(); hud.hide()
    }
    private func reset() { abandon(); turn.reset() }
}

struct VoiceSettings: View {
    @ObservedObject var voice: VoiceInput
    var body: some View {
        SettingsCard("语音输入", symbol: "mic") {
            Toggle("启用按住说话", isOn: $voice.options.enabled)
            Picker("快捷键组合", selection: $voice.options.preset) {
                ForEach(VoiceHotKeys.Preset.allCases) { Text($0.title).tag($0) }
            }
            Picker("转写语言", selection: $voice.options.language) {
                ForEach(VoiceInput.Language.allCases) { Text($0.title).tag($0) }
            }
            let chord = voice.options.preset.title
            Text("按住 \(chord)R 说话，松开停录。看完转写后按 \(chord)↩ 发送，或按 \(chord)⌫ 取消。无需打开聊天窗口。")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            LabeledContent("麦克风", value: permissionTitle(voice.microphone))
            LabeledContent("语音识别", value: permissionTitle(voice.speech))
            if voice.requestingPermissions {
                HStack { ProgressView().controlSize(.small); Text("等待 macOS 授权…") }
            } else if voice.options.enabled && !voice.permissionsReady {
                HStack {
                    if voice.canRequestPermissions { Button("申请语音权限") { voice.requestPermissions() } }
                    Button("打开系统权限设置") { voice.openPermissionSettings() }
                }
            }
            Text("开启后先申请麦克风和语音识别权限，授权时不会录音。音频不保存、不上传；只有确认后的文字发送给 pi。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem = voice.shortcutStatus ?? voice.problem { Text(problem).foregroundStyle(.orange) }
        }.onAppear { voice.visitSettings() }
    }
    private func permissionTitle(_ state: VoicePermission) -> String {
        switch state {
        case .pending: return "尚未授权"
        case .allowed: return "已允许"
        case .denied: return "未允许"
        case .restricted: return "受系统限制"
        }
    }
}
