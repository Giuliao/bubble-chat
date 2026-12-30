import SwiftUI
import AppKit
import ChatCore
import AppUpdateFeature

@MainActor final class ConnectionDraft: ObservableObject {
    @Published var path = "" { didSet { editingChanged() } }
    @Published var model = "" { didSet { editingChanged() } }
    @Published var profile = "" { didSet { editingChanged() } }
    @Published var extensions = false { didSet { editingChanged(immediate: true) } }
    @Published var codexPath = "" { didSet { editingChanged() } }
    @Published var codexHome = "" { didSet { editingChanged() } }
    @Published var codexModel = "" { didSet { editingChanged() } }
    @Published var mcodePath = "" { didSet { editingChanged() } }
    @Published var mcodePermission: AgentPermission = .approval { didSet { editingChanged(immediate: true) } }
    @Published var dshPath = "" { didSet { invalidateDSHProviders(); editingChanged() } }
    @Published var dshModel = "" { didSet { editingChanged() } }
    @Published private(set) var dshProvider: DSHProvider = .official
    @Published private(set) var dshProviderModel = ""
    @Published private(set) var dshProviders: [DSHProviderOption] = []
    @Published private(set) var dshLoading = false
    @Published private(set) var dshCatalogError: String?
    private var dshProbe: (() -> Void)?
    private var dshRequest = UUID()

    var dshModels: [DSHModelOption] { dshProviders.first { $0.id == dshProvider }?.models ?? [] }
    var needsDSHModel: Bool { dshProvider != .official && dshProviderModel.isEmpty }

    func chooseDSHProvider(_ provider: DSHProvider) {
        guard dshProvider != provider else { return }
        dshProvider = provider
        dshProviderModel = ""
        editingChanged(immediate: true)
    }

    func chooseDSHModel(_ id: String) {
        guard dshProvider != .official, dshModels.contains(where: { $0.id == id }) else { return }
        dshProviderModel = id
        editingChanged(immediate: true)
    }

    private func invalidateDSHProviders() {
        dshRequest = UUID(); dshProbe?(); dshProbe = nil
        dshLoading = false; dshProviders = []; dshCatalogError = nil
    }

    func refreshDSHProviders() {
        invalidateDSHProviders()
        guard let chat else { return }
        let token = dshRequest
        dshLoading = true
        let path = dshPath.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let cancel = try chat.discoverDSHProviders(dshPath: path.isEmpty ? nil : path) { [weak self] result in
                guard let self, self.dshRequest == token else { return }
                self.dshLoading = false; self.dshProbe = nil
                switch result {
                case .success(let entries): self.dshProviders = entries
                case .failure(let error): self.dshCatalogError = error.localizedDescription
                }
            }
            if dshLoading { dshProbe = cancel }
        } catch { dshLoading = false; dshCatalogError = error.localizedDescription }
    }
    @Published var dshPermission: AgentPermission = .approval { didSet { editingChanged(immediate: true) } }
    @Published var dshKeyInput = ""
    @Published private(set) var dshKeySaved = false
    @Published private(set) var dshMessage = ""
    @Published private(set) var dshError = false
    @Published var piPermission: AgentPermission = .approval { didSet { editingChanged(immediate: true) } }
    @Published var codexPermission: AgentPermission = .approval { didSet { editingChanged(immediate: true) } }
    @Published private(set) var message = ""
    @Published private(set) var isError = false
    enum CodexLoginState: Equatable {
        case idle, checking, authorizing, authorized, unavailable, failed(String)
        var busy: Bool { self == .checking || self == .authorizing }
    }
    @Published private(set) var codexLogin: CodexLoginState = .idle {
        didSet { if oldValue.busy && !codexLogin.busy && canSave { editingChanged() } }
    }
    private let loginProcess = CodexLoginProcess()
    private var saved: Configuration?
    private let root: URL
    private weak var chat: ChatSession?
    private var pendingSave: Task<Void, Never>?
    init(chat: ChatSession) {
        self.chat = chat
        self.root = chat.root
        do {
            let c = try Configuration.prepare(at: root)
            path = c.piPath ?? ""; model = c.model ?? ""; profile = c.piAgentDir ?? ""; extensions = c.loadPiExtensions == true
            codexPath = c.codexPath ?? ""; codexHome = c.codexHome ?? ""; codexModel = c.codexModel ?? ""
            piPermission = c.piPermission ?? .approval; codexPermission = c.codexPermission ?? .approval
            dshPath = c.dshPath ?? ""; dshModel = c.dshModel ?? ""; dshPermission = c.dshPermission ?? .approval
            dshProvider = c.dshProvider ?? .official
            dshProviderModel = dshProvider == .traex ? c.dshTraexModel ?? "" : c.dshDiscoveredModel ?? ""
            mcodePath = c.mcodePath ?? ""; mcodePermission = c.mcodePermission ?? .approval
            dshKeySaved = DSHRuntime.hasSavedKey(at: root)
            saved = c
        }
        catch { message = error.localizedDescription; isError = true }
    }
    private var edited: Configuration? {
        guard var c = saved else { return nil }
        func optional(_ text: String) -> String? { let t = text.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }
        c.piPath = optional(path); c.piAgentDir = optional(profile); c.model = optional(model)
        c.codexPath = optional(codexPath); c.codexHome = optional(codexHome); c.codexModel = optional(codexModel)
        c.dshPath = optional(dshPath); c.dshModel = optional(dshModel)
        // Merely browsing the catalog must not replace an already-working provider.
        if dshProvider == .official { c.dshProvider = c.dshProvider == nil ? nil : .official }
        else if let selection = optional(dshProviderModel) {
            if dshProvider == .traex { c.dshTraexModel = selection }
            else { c.dshDiscoveredModel = selection }
            c.dshProvider = dshProvider
        }
        c.mcodePath = optional(mcodePath)
        if (c.mcodePermission ?? .approval) != mcodePermission { c.mcodePermission = mcodePermission }
        if (c.dshPermission ?? .approval) != dshPermission { c.dshPermission = dshPermission }
        if (c.piPermission ?? .approval) != piPermission { c.piPermission = piPermission }
        if (c.codexPermission ?? .approval) != codexPermission { c.codexPermission = codexPermission }
        if (c.loadPiExtensions == true) != extensions { c.loadPiExtensions = extensions }
        return c
    }
    var canSave: Bool { saved != nil && edited != saved }
    private func editingChanged(immediate: Bool = false) {
        pendingSave?.cancel()
        if immediate { _ = applyEdits(); return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            _ = self?.applyEdits()
        }
    }

    @discardableResult func applyEdits() -> Bool {
        pendingSave?.cancel(); pendingSave = nil
        guard !codexLogin.busy, let c = edited, let saved else { return false }
        guard c != saved else { if isError { message = ""; isError = false }; return true }
        do {
            for (backend, path, previous) in [("Pi", c.piPath, saved.piPath), ("Codex", c.codexPath, saved.codexPath), ("DSH", c.dshPath, saved.dshPath), ("MCode", c.mcodePath, saved.mcodePath)] {
                guard let p = path, p != previous else { continue }
                let s = (p as NSString).expandingTildeInPath; var dir: ObjCBool = false
                guard s.hasPrefix("/"), FileManager.default.fileExists(atPath: s, isDirectory: &dir), !dir.boolValue, FileManager.default.isExecutableFile(atPath: s) else { throw ChatFailure("\(backend) 路径需指向可执行文件。") }
            }
            for (backend, path, previous) in [("Pi", c.piAgentDir, saved.piAgentDir), ("Codex", c.codexHome, saved.codexHome)] {
                guard let p = path, p != previous else { continue }
                var dir: ObjCBool = false; let s = (p as NSString).expandingTildeInPath
                guard s.hasPrefix("/"), FileManager.default.fileExists(atPath: s, isDirectory: &dir), dir.boolValue else { throw ChatFailure("\(backend) 配置目录不存在，请检查路径。") }
            }
            let loginChanged = saved.codexPath != c.codexPath || saved.codexHome != c.codexHome
            var changed = Set<String>()
            if loginChanged || saved.codexModel != c.codexModel || saved.codexPermission != c.codexPermission { changed.insert("codex") }
            if saved.dshPath != c.dshPath || saved.dshProvider != c.dshProvider || saved.dshPermission != c.dshPermission ||
                (saved.dshTraexModel != c.dshTraexModel || saved.dshModel != c.dshModel || saved.dshDiscoveredModel != c.dshDiscoveredModel) { changed.insert("dsh") }
            if saved.piPath != c.piPath || saved.piAgentDir != c.piAgentDir || saved.model != c.model ||
                saved.piPermission != c.piPermission || saved.loadPiExtensions != c.loadPiExtensions { changed.insert("pi") }
            if saved.mcodePath != c.mcodePath || saved.mcodePermission != c.mcodePermission { changed.insert("mcode") }
            try c.saveConnection(at: root); self.saved = c; isError = false; message = ""
            if loginChanged {
                codexLogin = .idle
                if usesDedicatedCodex {
                    changed.remove("codex")
                    refreshCodexLogin(reloadOnSuccess: true)
                }
            }
            chat?.applyConnectionChanges(for: changed)
            return true
        } catch { isError = true; message = error.localizedDescription; return false }
    }

    func updateDSHKey(remove: Bool = false) -> Bool {
        do {
            if remove { try DSHRuntime.removeKey(at: root) }
            else { try DSHRuntime.saveKey(dshKeyInput, at: root) }
            dshKeyInput = ""; dshKeySaved = !remove; dshError = false
            dshMessage = remove ? "已改用终端凭据。" : "已选择应用专用 Key，尚未验证认证。"
            chat?.applyConnectionChanges(for: ["dsh"])
            return true
        } catch { dshError = true; dshMessage = error.localizedDescription; return false }
    }

    var usesDedicatedCodex: Bool { CodexSetup.usesManagedProfile(saved?.codexHome, at: root) }
    var hasUnsavedCodexPath: Bool { edited?.codexPath != saved?.codexPath }
    var hasUnsavedCodexHome: Bool { edited?.codexHome != saved?.codexHome }

    func prepareDedicatedCodex() {
        guard saved != nil, !codexLogin.busy, !hasUnsavedCodexPath else { return }
        do {
            try CodexSetup.prepare(at: root)
            saved = try Configuration.prepare(at: root)
            codexHome = saved?.codexHome ?? ""
            isError = false; message = "已选择 Bubble Chat 专用 Codex 配置。"
            refreshCodexLogin(offerLogin: true)
        } catch { codexLogin = .failed(error.localizedDescription) }
    }

    func refreshCodexLogin(offerLogin: Bool = false, reloadOnSuccess: Bool = false) {
        guard usesDedicatedCodex, !codexLogin.busy else { return }
        codexLogin = .checking
        do {
            try loginProcess.start(.status, at: root, environment: chat?.agentLaunchEnvironment(for: "codex") ?? ProcessInfo.processInfo.environment) { [weak self] result in
                guard let self else { return }
                switch result {
                case .exited(0):
                    self.codexLogin = .authorized
                    if reloadOnSuccess { self.chat?.applyConnectionChanges(for: ["codex"]) }
                case .exited(1):
                    self.codexLogin = .unavailable
                    if offerLogin { self.authorizeCodex() }
                case .timedOut: self.codexLogin = .failed("检查登录状态超时，请重试。")
                case .cancelled: self.codexLogin = .idle
                default: self.codexLogin = .failed("无法确认 Codex 登录状态。请检查 CLI 后重试。")
                }
            }
        } catch { codexLogin = .failed(error.localizedDescription) }
    }

    func authorizeCodex() {
        guard usesDedicatedCodex, !codexLogin.busy, !hasUnsavedCodexPath, !hasUnsavedCodexHome else { return }
        codexLogin = .authorizing
        do {
            try loginProcess.start(.login, at: root, environment: chat?.agentLaunchEnvironment(for: "codex") ?? ProcessInfo.processInfo.environment) { [weak self] result in
                guard let self else { return }
                switch result {
                case .exited(0): self.codexLogin = .idle; self.refreshCodexLogin(reloadOnSuccess: true)
                case .cancelled: self.codexLogin = .unavailable
                case .timedOut: self.codexLogin = .failed("网页登录超时，可以重新发起。")
                default: self.codexLogin = .failed("网页登录未完成。请确认浏览器和网络可用，再重试。")
                }
            }
        } catch { codexLogin = .failed(error.localizedDescription) }
    }

    func cancelCodexLogin() { loginProcess.cancel() }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case updates = "软件更新"
    case shortcuts = "快捷键", theme = "外观", voice = "语音输入", appearance = "文字与颜色", placement = "位置与打字", timing = "显示时间", monitors = "主动提醒", companion = "随口聊", rss = "RSS 订阅", connection = "Agent 连接"
    var id: Self { self }
    var isBubble: Bool { self == .appearance || self == .placement || self == .timing }
    var icon: String {
        switch self { case .updates: return "arrow.triangle.2.circlepath"; case .shortcuts: return "keyboard"; case .theme: return "circle.lefthalf.filled"; case .voice: return "mic"; case .appearance: return "textformat"; case .placement: return "rectangle.3.group"; case .timing: return "timer"; case .monitors: return "bell.badge"; case .companion: return "sparkles"; case .rss: return "dot.radiowaves.left.and.right"; case .connection: return "terminal" }
    }
}

private final class PreferencesNavigation: ObservableObject {
    @Published var page: SettingsPage? = .theme
    @Published var selectedAgent: String?
}

struct AllSettings: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @StateObject private var navigation = PreferencesNavigation()
    @StateObject private var coordinates = CoordinatesDraft()
    @ObservedObject var prefs: BubblePreferences
    let updates: AppUpdates
    let monitor: MonitorCoordinator
    let companion: Companion
    let voice: VoiceInput
    let chatShortcut: ChatShortcutSettings
    let rssPage: () -> AnyView
    @ObservedObject var connection: ConnectionDraft
    @ObservedObject var chat: ChatSession
    let preview: (BubblePreviewSample) -> Void
    let openFolder, openDiagnostics: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { navigation.page }, set: { if let page = $0 { navigation.page = page } })) {
                Section("通用") {
                    Label(SettingsPage.theme.rawValue, systemImage: SettingsPage.theme.icon).tag(SettingsPage.theme)
                    Label(SettingsPage.shortcuts.rawValue, systemImage: SettingsPage.shortcuts.icon)
                        .accessibilityIdentifier("settings.chatShortcut").tag(SettingsPage.shortcuts)
                    Label(SettingsPage.voice.rawValue, systemImage: SettingsPage.voice.icon).tag(SettingsPage.voice)
                    Label(SettingsPage.updates.rawValue, systemImage: SettingsPage.updates.icon)
                        .accessibilityIdentifier("settings.updates").tag(SettingsPage.updates)
                }
                Section("桌面气泡") {
                    ForEach(SettingsPage.allCases.filter(\.isBubble)) { page in
                        Label(page.rawValue, systemImage: page.icon)
                            .accessibilityIdentifier(page == .placement ? "settings.bubble.placement" : "settings.bubble.\(page.icon)")
                            .tag(page)
                    }
                }
                Section("服务") {
                    ForEach(SettingsPage.allCases.filter { !$0.isBubble && $0 != .theme && $0 != .shortcuts && $0 != .voice && $0 != .updates }) { page in
                        Label(page.rawValue, systemImage: page.icon).accessibilityIdentifier("settings.service.\(page.icon)").tag(page)
                    }
                }
            }.listStyle(.sidebar).accessibilityLabel("设置分类").frame(width: 174)
            Divider()
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    let page = navigation.page ?? .theme
                    Group {
                        switch page {
                        case .updates: SoftwareUpdateSettings(updates: updates)
                        case .theme: themeSection
                        case .shortcuts: ChatShortcutView(settings: chatShortcut)
                        case .voice: VoiceSettings(voice: voice)
                        case .appearance, .placement, .timing: BubbleSettings(page: page, prefs: prefs)
                        case .monitors: MonitorSettings(monitor: monitor, draft: coordinates)
                        case .companion: CompanionSettings(companion: companion)
                        case .rss: rssPage()
                        case .connection: connectionSection
                        }
                    }.frame(maxWidth: .infinity, alignment: .topLeading).padding(18)
                }.id(navigation.page)
                Divider()
                HStack {
                    Button("打开配置目录", action: openFolder)
                    Button("诊断日志", action: openDiagnostics); Spacer()
                    let page = navigation.page ?? .theme
                    if page == .theme || page.isBubble {
                        Button("Markdown 示例") { preview(.markdown) }
                            .accessibilityIdentifier("settings.bubble.previewMarkdown")
                        Button("预览冒泡") { preview(.conversation) }
                            .help("预览日常中文对话的短句和长段落")
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("settings.bubble.preview")
                    }
                }.padding(12)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }.frame(minWidth: 640, minHeight: 360)
            .tint(Color(nsColor: prefs.value.accent(dark: colorScheme == .dark).native))
    }
    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            themePicker
            AppIconPicker(selection: $prefs.value.appIcon)
            SettingsCard("强调色", symbol: "paintpalette") {
                accentPicker("浅色模式", dark: false, value: $prefs.value.lightAccent)
                accentPicker("深色模式", dark: true, value: $prefs.value.darkAccent)
                Text("用于聊天按钮、选中状态和语音波形。桌面气泡的文字与背景颜色可单独设置。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SettingsCard("聊天窗口背景", symbol: "macwindow") {
                Toggle("毛玻璃", isOn: $prefs.value.chatFrostedGlass)
                    .accessibilityIdentifier("settings.chat.glass")
                if prefs.value.chatFrostedGlass {
                    blurSlider("聊天毛玻璃模糊度", value: $prefs.value.chatBlurStrength, id: "settings.chat.blur")
                }
                opacitySlider("聊天背景不透明度", value: $prefs.value.chatBackgroundOpacity,
                              fallback: prefs.value.chatOpacity(dark: colorScheme == .dark))
            }
            SettingsCard("桌面气泡背景", symbol: "circle.dotted") {
                Toggle("毛玻璃", isOn: $prefs.value.bubbleFrostedGlass)
                    .accessibilityIdentifier("settings.bubble.glass")
                if prefs.value.bubbleFrostedGlass {
                    blurSlider("气泡毛玻璃模糊度", value: $prefs.value.bubbleBlurStrength, id: "settings.bubble.blur")
                }
                opacitySlider("气泡背景不透明度", value: $prefs.value.bubbleBackgroundOpacity,
                              fallback: prefs.value.forDisplay(systemDark: colorScheme == .dark).bezelColor.alpha)
            }
            if reduceTransparency {
                Text("macOS 已开启「减少透明度」。背景暂以纯色显示，仍可调整并保存效果。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("模糊度越高，背后的内容越模糊；调到 0% 时不模糊。不透明度只控制底色，100% 时完全遮住背景。两项都不影响文字。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func accentPicker(_ title: String, dark: Bool, value: Binding<BubbleColor?>) -> some View {
        HStack {
            ColorPicker(title, selection: Binding(get: {
                Color(nsColor: prefs.value.accent(dark: dark).native)
            }, set: { selected in
                guard let color = NSColor(selected).usingColorSpace(.sRGB) else { return }
                value.wrappedValue = BubbleColor(color.redComponent, color.greenComponent, color.blueComponent)
            }), supportsOpacity: false)
            Spacer()
            Button("恢复默认") { value.wrappedValue = nil }.disabled(value.wrappedValue == nil)
                .accessibilityLabel("恢复\(title)强调色")
        }
    }
    private func opacitySlider(_ title: String, value: Binding<Double?>, fallback: Double) -> some View {
        let level = Binding(get: { value.wrappedValue ?? fallback }, set: { value.wrappedValue = $0 })
        return percentageSlider(title, level: level, id: nil, isDefault: value.wrappedValue == nil) { value.wrappedValue = nil }
    }

    private func blurSlider(_ title: String, value: Binding<Double>, id: String) -> some View {
        percentageSlider(title, level: value, id: id, isDefault: value.wrappedValue == BubbleOptions.defaultBlurStrength) {
            value.wrappedValue = BubbleOptions.defaultBlurStrength
        }
    }

    private func percentageSlider(_ title: String, level: Binding<Double>, id: String?, isDefault: Bool,
                                  reset: @escaping () -> Void) -> some View {
        let percent = level.wrappedValue.formatted(.percent.precision(.fractionLength(0)))
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout)
            HStack {
                Slider(value: level, in: 0...1, step: 0.01)
                    .accessibilityLabel(title).accessibilityValue(percent)
                    .accessibilityIdentifier(id ?? title)
                Text(percent).monospacedDigit().foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
                Button("默认", action: reset)
                    .disabled(isDefault).accessibilityLabel("恢复\(title)默认值")
            }
        }
    }
    private var themePicker: some View {
        SettingsCard("应用主题", symbol: SettingsPage.theme.icon) {
            Picker("应用主题", selection: $prefs.value.theme) {
                Text("跟随系统").tag(AppTheme.system)
                Text("浅色").tag(AppTheme.light)
                Text("深色").tag(AppTheme.dark)
            }.pickerStyle(.segmented)
            Text("跟随系统时，macOS 切换浅色或深色，应用也会同步切换。")
                .font(.caption).foregroundStyle(.secondary)
            Text(prefs.value.customBubbleColors ? "气泡正在使用自定义配色，可在「文字与颜色」恢复跟随主题。" : "聊天、设置和桌面气泡会同步换色。")
                .font(.caption).foregroundStyle(.secondary)
            if let problem = prefs.problem { Text(problem).font(.caption).foregroundStyle(.orange) }
        }
    }
    @ViewBuilder private var codexLoginStatus: some View {
        switch connection.codexLogin {
        case .checking:
            ProgressView("正在检查登录状态…").controlSize(.small)
        case .authorizing:
            ProgressView("请在默认浏览器完成授权…").controlSize(.small)
        case .authorized:
            Label("专用配置已登录", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
        case .unavailable:
            Text("专用配置尚未登录").foregroundStyle(.secondary).font(.caption)
        case .failed(let message):
            Text(message).foregroundStyle(.orange).font(.caption)
        case .idle:
            Text(connection.usesDedicatedCodex ? "专用配置 · 等待检查" : "尚未启用专用配置")
                .foregroundStyle(.secondary).font(.caption)
        }
    }

    private var connectionSection: some View {
        let selected = navigation.selectedAgent ?? chat.agentID
        let needsCodexLogin = selected == "codex" && connection.usesDedicatedCodex && connection.codexLogin != .authorized
        return VStack(alignment: .leading, spacing: 12) {
        SettingsCard("Agent 连接", symbol: "terminal") {
            Picker("聊天后端", selection: Binding(get: { selected }, set: { navigation.selectedAgent = $0 })) {
                if selected.isEmpty { Text("未检测到已安装后端").tag("") }
                ForEach(chat.availableAgents, id: \.id) { agent in
                    Text(agent.name + (chat.isAgentInstalled(agent.id) ? "" : chat.isDetectingAgents ? "（检测中）" : "（未检测到）")).tag(agent.id)
                }
            }
            HStack {
                Text("当前：\(chat.agentName) · 仅同步打开的会话").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(selected == chat.agentID ? "重新连接" : "切换后端") {
                    guard !connection.canSave || connection.applyEdits() else { return }
                    if selected == chat.agentID { chat.reloadAgent() }
                    else { _ = chat.switchAgent(selected) }
                }
                .disabled((selected == chat.agentID && !chat.connectionNeedsReload && chat.phase != .offline) ||
                          !(chat.canChangeSession || chat.phase == .offline) || needsCodexLogin ||
                          selected.isEmpty || (selected == "dsh" && connection.needsDSHModel) || (connection.canSave && connection.codexLogin.busy))
            }
            HStack {
                Button("重新检测") {
                    guard !connection.canSave || connection.applyEdits() else { return }
                    chat.refreshAgentDiscovery()
                }.disabled(chat.isDetectingAgents)
                 .help("先搜索常见安装目录，再用默认登录 shell 查找未发现的 CLI。")
                if chat.isDetectingAgents { ProgressView("正在检测本机 Agent…").controlSize(.small) }
            }
            if needsCodexLogin && selected != chat.agentID {
                Text("完成下方 Codex 登录后即可切换，当前会话会保留。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if chat.phase == .connecting { ProgressView("正在连接并同步当前对话…").controlSize(.small) }
            else if chat.connectionNeedsReload && (chat.phase == .generating || chat.phase == .stopping || chat.managingDelivery) {
                Text("设置已保存，当前操作结束后自动应用。").font(.caption).foregroundStyle(.secondary)
            }
            if connection.isError { Text(connection.message).font(.caption).foregroundStyle(.orange) }
            if let notice = chat.notice { Text(notice).font(.caption).foregroundStyle(.orange) }
        }
        if selected == "dsh" { dshSection; piSection; codexSection; mcodeSection }
        else if selected == "codex" { codexSection; piSection; dshSection; mcodeSection }
        else if selected == "mcode" { mcodeSection; piSection; codexSection; dshSection }
        else { piSection; codexSection; dshSection; mcodeSection }
        Text(connection.message.isEmpty ? "连接设置自动保存，当前后端会在空闲时重新连接。" : connection.message)
            .font(.caption).foregroundColor(connection.isError ? .orange : .secondary)
        }
    }

    private var piSection: some View {
        SettingsCard("Pi", symbol: "terminal") {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow { Text("可执行文件"); TextField("自动查找 pi", text: $connection.path).accessibilityLabel("pi 可执行文件") }
                GridRow { Text("配置目录"); TextField("沿用 pi 的配置目录", text: $connection.profile).accessibilityLabel("pi 配置目录") }
                GridRow { Text("模型"); TextField("默认模型，或 provider/model", text: $connection.model).accessibilityLabel("pi 模型") }
            }
            permissions("Pi 工具权限", selection: $connection.piPermission)
            Text("常规审批会确认每次模型工具调用，不是系统沙箱。内置 MCP 可沿用 Pi 配置。")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("加载受信任的 Pi 扩展", isOn: $connection.extensions).help("第三方扩展可直接执行本机代码，不受逐次工具审批约束。")
        }
    }

    private func permissions(_ label: String, selection: Binding<AgentPermission>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Picker(label, selection: selection) {
                ForEach(AgentPermission.allCases) { mode in Text(mode.label).tag(mode) }
            }
            if selection.wrappedValue == .fullAccess {
                Label("可在当前用户权限下执行命令、访问文件和网络，不再逐次审批。仅用于主动聊天。", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var dshSection: some View {
        SettingsCard("DeepSeek Harness", symbol: "terminal") {
            Text("使用系统上已安装的 dsh，不在应用内安装或更新。连接时会检查兼容性，不兼容则保留当前后端。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Picker("模型提供方", selection: Binding(get: { connection.dshProvider }, set: { connection.chooseDSHProvider($0) })) {
                    if !connection.dshProviders.contains(where: { $0.id == .official }) {
                        Text(DSHProvider.official.label).tag(DSHProvider.official)
                    }
                    ForEach(connection.dshProviders) { Text($0.id == .official ? $0.id.label : $0.name).tag($0.id) }
                    if connection.dshProvider != .official && !connection.dshProviders.contains(where: { $0.id == connection.dshProvider }) {
                        Text(connection.dshProvider.label + (connection.dshLoading ? "（检测中）" : "（未检测到）")).tag(connection.dshProvider)
                    }
                }
                Button("刷新提供方") { connection.refreshDSHProviders() }.disabled(connection.dshLoading)
            }
            if connection.dshLoading { ProgressView("正在发现 DSH 提供方和模型…").controlSize(.small) }
            if let error = connection.dshCatalogError { Text(error).font(.caption).foregroundStyle(.orange) }
            if connection.dshProvider == .official { deepSeekKeySettings }
            else { dshCatalogModelSettings }
            DisclosureGroup("高级设置") {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                    GridRow { Text("可执行文件"); TextField("自动查找系统 dsh", text: $connection.dshPath) }
                    if connection.dshProvider == .official {
                        GridRow { Text("模型"); TextField(DSHRuntime.defaultModel, text: $connection.dshModel) }
                    }
                }.padding(.top, 4)
            }
            permissions("DSH 工具权限", selection: $connection.dshPermission)
            Text("常规审批使用 DSH 的工作区沙箱。仅在可以展示操作详情时请求确认。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            if chat.isAgentInstalled("dsh"), connection.dshProviders.isEmpty, !connection.dshLoading, connection.dshCatalogError == nil {
                connection.refreshDSHProviders()
            }
        }
    }

    private var dshCatalogModelSettings: some View {
        VStack(alignment: .leading, spacing: 6) {
            if connection.dshProvider == .traex {
                Text("沿用 DSH Desktop 的有效 TraeX 授权。若未发现模型，请在 Desktop 确认登录后刷新。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Picker("模型", selection: Binding(get: { connection.dshProviderModel }, set: { connection.chooseDSHModel($0) })) {
                if connection.dshProviderModel.isEmpty { Text("请选择模型").tag("") }
                else if !connection.dshModels.contains(where: { $0.id == connection.dshProviderModel }) {
                    Text(connection.dshProviderModel).tag(connection.dshProviderModel)
                }
                ForEach(connection.dshModels) { Text($0.name).tag($0.id).help($0.id) }
            }.disabled(connection.dshModels.isEmpty || connection.dshLoading)
        }
    }

    private var mcodeSection: some View {
        SettingsCard("MiniMax MCode", symbol: "terminal") {
            TextField("自动查找系统 mcode", text: $connection.mcodePath)
                .accessibilityLabel("MCode 可执行文件")
            permissions("MCode 工具权限", selection: $connection.mcodePermission)
            Text("沿用终端 MCode 的模型和登录。若未登录，在终端运行 mcode login；此后端暂不运行独立的后台摘要或提醒生成。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var deepSeekKeySettings: some View {
            Text(connection.dshKeySaved ? "当前使用应用专用 API Key。移除后可沿用终端 dsh 的 Key。" : "默认沿用终端 dsh 已保存的 DeepSeek API Key，无需重新输入。")
                .font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("使用单独的 API Key（可选）") {
                HStack {
                    SecureField(connection.dshKeySaved ? "已保存应用专用 Key" : "DeepSeek API Key", text: $connection.dshKeyInput)
                        .onSubmit { _ = connection.updateDSHKey() }
                    Button("使用此 Key") { _ = connection.updateDSHKey() }
                        .disabled(connection.dshKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if connection.dshKeySaved { Button("改用终端凭据") { _ = connection.updateDSHKey(remove: true) } }
                }.padding(.top, 4)
            }
            if !connection.dshMessage.isEmpty {
                Text(connection.dshMessage).font(.caption).foregroundColor(connection.dshError ? .orange : .secondary)
            }
    }

    private var codexSection: some View {
        SettingsCard("Codex", symbol: "terminal") {
            Text("使用 Bubble Chat 专用配置，不改动终端 Codex 的配置、MCP 或登录。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                codexLoginStatus
                Spacer()
                if connection.codexLogin == .authorizing {
                    Button("取消登录") { connection.cancelCodexLogin() }
                } else if !connection.usesDedicatedCodex {
                    Button("启用专用配置并登录…") { connection.prepareDedicatedCodex() }
                        .buttonStyle(.borderedProminent)
                        .disabled(connection.codexLogin.busy || connection.hasUnsavedCodexPath || chat.phase == .connecting)
                } else if !connection.codexLogin.busy {
                    Button("检查登录状态") { connection.refreshCodexLogin() }
                    if connection.codexLogin != .authorized {
                        Button("在浏览器登录…") { connection.authorizeCodex() }
                            .buttonStyle(.borderedProminent)
                            .disabled(connection.hasUnsavedCodexPath || connection.hasUnsavedCodexHome || chat.phase == .connecting)
                    }
                }
            }
            if connection.hasUnsavedCodexPath || connection.hasUnsavedCodexHome {
                Text("可执行文件和配置目录校验通过后，登录入口会使用新设置。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("高级设置") {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 5) {
                    GridRow { Text("可执行文件"); TextField("自动查找 codex", text: $connection.codexPath).accessibilityLabel("Codex 可执行文件") }
                    GridRow { Text("配置目录"); TextField("沿用 CLI 的默认配置目录", text: $connection.codexHome).accessibilityLabel("Codex 配置目录") }
                    GridRow { Text("模型"); TextField("沿用 CLI 默认模型", text: $connection.codexModel).accessibilityLabel("Codex 模型") }
                }.padding(.top, 4).disabled(connection.codexLogin.busy)
            }
            permissions("Codex 工具权限", selection: $connection.codexPermission)
            Text("常规审批使用 Codex 的工作区沙箱，只在 Codex 请求时审批。搜索和 MCP 由当前 Codex 配置决定。")
                .font(.caption).foregroundStyle(.secondary)
        }.onAppear { if connection.codexLogin == .idle { connection.refreshCodexLogin() } }
    }
}
