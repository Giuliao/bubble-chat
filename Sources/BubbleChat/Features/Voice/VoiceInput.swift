import VoiceFeature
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
    @Published private(set) var dictationBlocked = false
    var permissionsReady: Bool { microphone == .allowed && speech == .allowed }
    var canRequestPermissions: Bool { VoiceRecognition.canRequest && VoiceRecognition.canPrompt }
    private let file: URL, chat: ChatSession, log: DiagnosticLog
    private let recognition = VoiceRecognition()
    private let hud: VoiceHUD
    private lazy var shortcuts = VoiceHotKeys { [weak self] action, pressed in self?.handle(action, pressed: pressed) }
    private var turn = VoiceTurn(), draft = VoiceDraft(), deadline: DispatchWorkItem?, auth: Task<Void, Never>?
    private var bareKeysActive = false
    private var authorizationGeneration = UUID()
    private var offeredPermissionSetup = false
    private var observers = Set<AnyCancellable>()
    private var active = false
    private var confirmationHeld = false
    private var recordKeyHeld = false
    private var suspensions = Set<Notification.Name>()

    init(chat: ChatSession, log: DiagnosticLog, prefs: BubblePreferences) {
        self.chat = chat; self.log = log; hud = VoiceHUD(prefs: prefs)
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
            self.auth = nil; self.requestingPermissions = false; self.turn.discard()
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
            // Release only clears key-repeat protection; it never stops or sends.
        case (.enter, true), (.keypadEnter, true), (.confirm, true):
            guard turn.phase != .idle, !confirmationHeld else { return }
            confirmationHeld = true
            enter()
        case (.enter, false), (.keypadEnter, false), (.confirm, false): confirmationHeld = false
        case (.escape, true), (.cancel, true):
            guard auth != nil || turn.phase != .idle else { return }
            log.note("voice canceled")
            cancelPermissionRequest(); abandon()
        default: break
        }
    }
    private func press() {
        log.note("voice record_shortcut_pressed")
        guard auth == nil else { return }
        switch turn.phase {
        case .recording:
            if turn.toggleRecording() == .finish { finish() }
            return
        case .processing: return
        case .idle, .preview: break
        }
        if !VoiceRecognition.authorized {
            refreshPermissions()
            if canRequestPermissions {
                notice("语音权限", "授权后请再按一次录音快捷键。", symbol: "mic")
                requestPermissions()
            } else { failure(.permission) }
            return
        }
        guard chat.phase == .ready, !chat.connectionNeedsReload else {
            abandon()
            if chat.phase == .offline { chat.connect() }
            let hint = chat.connectionNeedsReload ? "请先在聊天窗口重新连接，再使用语音输入。" : "请稍后再按录音快捷键。"
            notice("\(chat.agentName) 尚未就绪", hint, symbol: "exclamationmark.circle")
            return
        }
        guard turn.toggleRecording() == .start else { return }
        stopDeadline(); hud.hide()
        draft = VoiceDraft(); confirmationHeld = false
        bareKeysActive = shortcuts.beginSessionKeys()
        if !bareKeysActive { log.note("voice plain_keys_unavailable") }
        startRecording()
    }
    private func startRecording() {
        do {
            try recognition.start(locale: Locale(identifier: options.language.rawValue), level: { [weak self] value, sampledAt in
                guard let self, self.turn.phase == .recording else { return }
                self.draft.observe(level: value, at: sampledAt)
                self.hud.updateLevel(value)
            }, partial: { [weak self] snapshot in
                guard let self, self.turn.phase == .recording || self.turn.phase == .processing else { return }
                self.draft.replace(with: snapshot.text, segments: snapshot.segments, receivedAt: ProcessInfo.processInfo.systemUptime)
                self.hud.updateTranscript(self.draft.bubbles)
            }, diagnostic: { [log] domain, code in
                log.note("voice speech_error domain=\(domain) code=\(code)")
            }) { [weak self] result in
                self?.completed(result)
            }
        } catch { failure(error as? VoiceRecognition.Failure ?? .recognition); return }
        dictationBlocked = false
        log.note("voice recording_started")
        hud.showRecording(hint: voiceKeyHint)
        after(40) { [weak self] in
            guard let self, self.turn.finishRecording() else { return }
            self.finish()
        }
    }
    private func finish() {
        draft.markInputEnded(at: ProcessInfo.processInfo.systemUptime)
        recognition.finishRecording()
        hud.setStage(turn.sendRequested ? "正在整理后发送…" : "正在转写…", hint: voiceKeyHint)
        after(8) { [weak self] in self?.failure(.timeout) }
    }
    private func completed(_ result: Result<VoiceRecognition.Snapshot, VoiceRecognition.Failure>) {
        stopDeadline()
        switch result {
        case let .failure(error): failure(error)
        case let .success(snapshot):
            draft.replace(with: snapshot.text, segments: snapshot.segments, final: true, receivedAt: ProcessInfo.processInfo.systemUptime)
            switch turn.complete(draft.transcript) {
            case .ignored: break
            case .empty:
                abandon(); notice("没有识别到文字", "请再按一次录音快捷键。", symbol: "mic.slash")
            case .tooLong:
                abandon(); notice("语音草稿过长", "请缩短后重录；不会截断或发送。", symbol: "exclamationmark.circle")
            case .ready:
                log.note("voice draft_ready")
                if turn.sendRequested { sendDraft() }
                else {
                    hud.updateTranscript(draft.bubbles)
                    hud.setStage("待发送", hint: voiceKeyHint)
                    after(30) { [weak self] in self?.abandon() }
                }
            }
        }
    }
    private var voiceKeyHint: String {
        let chord = options.preset.title
        return bareKeysActive ? "Enter 发送 · Esc 取消" : "\(chord)↩ 发送 · \(chord)⌫ 取消"
    }
    private func enter() {
        if turn.requestSend() { finish() }
        else if turn.confirmedCandidate != nil { sendDraft() }
        else if turn.phase == .processing { hud.setStage("正在整理后发送…", hint: voiceKeyHint) }
    }
    private func sendDraft() {
        guard let candidate = turn.takeSendCandidate() else { return }
        abandon()
        if chat.send(candidate) {
            log.note("voice draft_sent")
            notice("已发送", "回复会在桌面冒泡。", symbol: "checkmark.circle", seconds: 1.8)
        } else { notice("未发送", "当前聊天后端无法接收消息，请稍后重录。", symbol: "exclamationmark.circle") }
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
        case .recognition: text = "本机识别未完成，请重录。"
        case .timeout: text = "本机转写超时，请重录。"
        case .dictationDisabled:
            dictationBlocked = true
            notice("macOS 听写已停用", "请在「系统设置 → 键盘 → 听写」开启后重试。", symbol: "mic.slash", seconds: 9)
            return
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
        stopDeadline(); recognition.cancel(); turn.discard(); draft = VoiceDraft(); hud.hide()
        shortcuts.endSessionKeys(); bareKeysActive = false; confirmationHeld = false
    }
    private func reset() { abandon() }

    func openDictationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct VoiceSettings: View {
    @ObservedObject var voice: VoiceInput
    var body: some View {
        SettingsCard("语音输入", symbol: "mic") {
            Toggle("启用快捷键录音", isOn: $voice.options.enabled)
            Picker("快捷键组合", selection: $voice.options.preset) {
                ForEach(VoiceHotKeys.Preset.allCases) { Text($0.title).tag($0) }
            }
            Picker("转写语言", selection: $voice.options.language) {
                ForEach(VoiceInput.Language.allCases) { Text($0.title).tag($0) }
            }
            let chord = voice.options.preset.title
            Text("按一下 \(chord)R 开始，边说边显示文字。按 Enter 停止并发送，按 Esc 取消。再按录音快捷键则只停止，不发送。")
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
            if voice.options.enabled && voice.permissionsReady {
                if voice.dictationBlocked {
                    Text("本机语音服务报告听写已停用。请开启 macOS 听写后重新录音；不会自动改用联网识别。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("打开键盘设置（听写）") { voice.openDictationSettings() }
            }
            Text("开启后先申请麦克风和语音识别权限，授权时不会录音。音频不保存、不上传；按 Enter 后才把最终转写发给当前聊天后端。普通键被占用时，胶囊会提示备用组合键。")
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
