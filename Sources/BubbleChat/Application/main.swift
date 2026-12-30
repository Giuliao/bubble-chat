import AppKit
import AppUpdateFeature
import Combine
import SwiftUI
import ChatCore
import BubbleDesktop
import RSSFeature
import CompanionFeature
import MonitoringFeature

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    #if BUBBLE_UI_TEST_HOST
    // The separate test app never opens the user's configuration or starts live services.
    private static func makeTestSession() -> ChatSession {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BubbleChatUITest-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            if ProcessInfo.processInfo.arguments.contains("--test-disk-review") {
                let logs = root.appendingPathComponent("Library/Logs", isDirectory: true)
                try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
                let fixture = logs.appendingPathComponent("sample.log")
                try Data(repeating: 65, count: 8192).write(to: fixture)
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: fixture.path)
            }
        }
        catch { fatalError("Cannot create a private UI test configuration directory") }
        return ChatSession(root: root, environment: [:], registry: AgentRegistry(backends: [], defaultID: ""))
    }
    let session = AppDelegate.makeTestSession()
    #else
    let session = ChatSession()
    #endif
    var panel: ChatPanel!, statusItem: NSStatusItem!
    private let statusMenu = NSMenu()
    private var statusMenuPresentation: AnyObject?
    private var quitting = false
    lazy var log = DiagnosticLog(root: session.root)
    lazy var prefs = BubblePreferences(root: session.root)
    lazy var bubbles = BubblePresenter(prefs: prefs, session: session, log: log)
    lazy var activity = ActivityHistory(root: session.root)
    private lazy var unread = UnreadMessages(root: session.root)
    private lazy var updates = AppUpdates()
    private let composer = Composer()
    private var unreadObservers = Set<AnyCancellable>()
    private var pendingReveal = false
    private var statusUnreadShine: BubbleMark.UnreadShine?
    private lazy var rssIntegration = RSSIntegration(chat: session)
    private lazy var rss = RSSController(root: session.root, ports: RSSPorts(
        summarize: { [weak self] prompt in
            guard let self else { throw CancellationError() }
            return try await self.rssIntegration.summarize(prompt)
        }, session: { [weak self] in self?.rssIntegration.readySession },
        deliver: { [weak self] digest, target, gate in await self?.rssIntegration.deliver(digest, to: target, gate: gate) ?? .wait },
        published: { [weak self] digest, target, deliveredAt, showBubble, gate in
            guard let self, !self.quitting else { return }
            self.recordActivity(digest.summary, source: .rss, at: deliveredAt, id: digest.id, sessionName: target)
            if showBubble, gate.allows(), self.session.currentSessionFile?.lastPathComponent == target {
                self.bubbles.showRSSDigest(digest)
            }
        },
        trace: { [log] event in log.note(event) }))
    lazy var voice = VoiceInput(chat: session, log: log, prefs: prefs)
    private lazy var chatShortcut = ChatShortcutSettings(root: session.root, registrar: ChatHotKey { [weak self] in self?.show() })
    private var openingChat: Task<Void, Never>?
    private var diskService: DiskCleanupService {
        #if BUBBLE_UI_TEST_HOST
        return DiskCleanupService(home: session.root)
        #else
        return DiskCleanupService()
        #endif
    }
    lazy var monitors = MonitorCoordinator(chat: session, log: log, diskService: diskService, diskAlert: { [weak self] text in
        guard let self, !self.quitting else { return }
        let id = UUID()
        self.bubbles.showMonitorAlert(text, trace: id.uuidString)
        self.recordActivity(text, source: .monitor, at: Date(), id: id, sessionName: nil)
    }, show: { [weak self] text, trace, localText in
        self?.deliver(text, from: .monitor, trace: trace, localText: localText)
    })
    lazy var companion = Companion(chat: session, log: log, show: { [weak self] in self?.deliver($0, from: .conversation, trace: $1) },
                                  preview: { [weak self] in self?.bubbles.showMonitorAlert($0, trace: $1) })
    private func deliver(_ text: String, from source: ActivityMessage.Source, trace: String, localText: String? = nil) {
        guard !quitting else { return }
        let id = UUID()
        let date = Date()
        // The local CPU snapshot shouldn't wait for chat delivery or model generation.
        if let localText { bubbles.showMonitorAlert(localText, trace: trace) }
        session.recordDelivery(text, source: source, id: id, at: date) { [weak self] recorded in
            guard let self, !self.quitting else { return }
            let sessionName = recorded ? self.session.currentSessionFile?.lastPathComponent : nil
            let result = self.recordActivity(localText ?? text, source: source, at: date, id: id, sessionName: sessionName)
            self.log.note("delivery id=\(trace) source=\(source.rawValue) history=\(result.rawValue) session=\(recorded ? "recorded" : "not_recorded")")
            if localText == nil { self.bubbles.showMonitorAlert(text, trace: trace) }
        }
    }
    @discardableResult private func recordActivity(_ text: String, source: ActivityMessage.Source, at date: Date, id: UUID, sessionName: String?) -> ActivityHistory.RecordResult {
        let result = activity.record(text, source: source, at: date, id: id, sessionName: sessionName)
        if result != .ignored, panel?.isKeyWindow != true || composer.showingRSS || (!composer.showingActivity && sessionName == nil) || composer.pinsUnreadPosition || composer.browsingFromGuide {
            unread.receiveActivity(id, sessionName: sessionName)
        }
        return result
    }

    private func watchUnread() {
        unread.$entries.map { !$0.isEmpty }.removeDuplicates().sink { [weak self] hasUnread in
            guard let self else { return }
            self.statusUnreadShine?.setUnread(hasUnread)
            self.statusItem.button?.setAccessibilityLabel(hasUnread ? "Bubble Chat，有未读消息" : "Bubble Chat")
        }.store(in: &unreadObservers)
        session.completedReply.sink { [weak self] line in
            guard let self, self.panel?.isKeyWindow != true || self.composer.showingActivity || self.composer.pinsUnreadPosition || self.composer.browsingFromGuide else { return }
            self.unread.receive(line, sessionName: self.session.currentSessionFile?.lastPathComponent)
        }.store(in: &unreadObservers)
        session.submittedPrompt.sink { [weak self] id in
            guard let self, let name = self.session.currentSessionFile?.lastPathComponent else { return }
            self.composer.pinsUnreadPosition = false; self.composer.revealedKey = nil
            self.composer.browsingFromGuide = false; self.composer.guideHover = nil
            self.unread.replied(in: name, to: id)
        }.store(in: &unreadObservers)
        session.sendFailure.sink { [weak self] text in
            guard let self, !self.quitting else { return }
            let id = UUID()
            self.bubbles.showMonitorAlert(text, trace: id.uuidString)
            self.recordActivity(text, source: .sendFailure, at: Date(), id: id, sessionName: nil)
        }.store(in: &unreadObservers)
        session.removedSession.sink { [weak self] in self?.unread.removedSession($0) }.store(in: &unreadObservers)
        session.$phase.combineLatest(session.$managingDelivery).receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.locateUnread()
        }.store(in: &unreadObservers)
    }

    private func locateUnread() {
        guard pendingReveal, panel?.isVisible == true, !composer.showingSessions else { return }
        guard session.phase != .connecting else { return }
        let current = session.currentSessionFile?.lastPathComponent
        for item in unread.entries {
            if item.sessionName == current, session.lines.contains(where: { $0.unreadKey == item.key }) {
                composer.showingActivity = false
            } else if let id = item.activityID, activity.messages.contains(where: { $0.id == id }) {
                composer.showingActivity = true; composer.showingRSS = false
            } else if let name = item.sessionName, name != current, let target = session.archive.conversation(named: name) {
                guard session.canChangeSession else { return }
                session.resume(target)
                if session.phase == .connecting { return }
                continue
            } else {
                if session.phase != .offline { unread.discardMissing(item) }
                continue
            }
            pendingReveal = false; composer.reveal = item
            return
        }
        composer.revealingUnread = false
        // Connecting from a cold launch can temporarily leave the session offline.
        if session.phase != .offline && session.phase != .generating && session.phase != .stopping && !session.managingDelivery { pendingReveal = false }
    }

    private func didReveal(_ item: UnreadMessage) {
        guard composer.reveal == item, panel.isVisible else { return }
        composer.pinsUnreadPosition = true
        if composer.showingActivity, item.activityID != nil {
            unread.readActivities(Set(activity.messages.map(\.id)))
        } else if let name = item.sessionName {
            unread.readConversation(name, matching: Set(session.lines.compactMap(\.unreadKey)))
        }
        composer.revealedKey = item.key
        composer.reveal = nil; composer.revealingUnread = false
    }

    lazy var selectionReview = SelectionReview(chat: session)
    private var preferencesWindow: NSWindow?
    private var settingsConnection: ConnectionDraft?
    private var diagnosticsWindow: NSWindow?
    private var sessionProbe: AnyCancellable?
    private var themeSubscription: AnyCancellable?
    private var iconSubscription: AnyCancellable?

    // This pasteboard belongs to the explicit OS Service invocation, not the general clipboard.
    @objc(reviewSelection:userData:error:)
    func reviewSelection(_ incoming: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        guard !quitting, let raw = incoming.string(forType: .string),
              let excerpt = CompanionSpeech.selectionExcerpt(raw) else {
            error?.pointee = "没有收到可分享的纯文本。"; return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.quitting else { return }
            self.selectionReview.open(excerpt)
        }
    }
    @objc func settings() {
        if preferencesWindow == nil {
            let connection = ConnectionDraft(chat: session)
            settingsConnection = connection
            let view = AllSettings(prefs: prefs, updates: updates, monitor: monitors, companion: companion, voice: voice, chatShortcut: chatShortcut, rssPage: { [rss] in AnyView(RSSSettings(rss: rss)) }, connection: connection, chat: session,
                                   preview: { [weak self] sample in self?.bubbles.preview(sample) }, openFolder: { [weak self] in self?.openConfig() },
                                   openDiagnostics: { [weak self] in self?.openDiagnostics() })
            let host = NSHostingController(rootView: view)
            host.sizingOptions = []
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]; window.title = "Bubble Chat 设置"; window.isReleasedWhenClosed = false
            window.setAccessibilityIdentifier("settings.window")
            window.contentMinSize = NSSize(width: 640, height: 360)
            let room = (panel?.screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 1100, height: 800)
            window.setContentSize(NSSize(width: min(800, room.width - 30), height: min(480, room.height - 64)))
            window.level = NSApp.isActive ? .floating : .normal
            window.center(); preferencesWindow = window
        }
        NSApp.activate(ignoringOtherApps: true); preferencesWindow?.makeKeyAndOrderFront(nil)
    }

    // Keep Settings above our floating chat only while Bubble Chat is active.
    // A normal-level Settings window can sit behind Finder without losing its state.
    func applicationDidBecomeActive(_ note: Notification) {
        preferencesWindow?.level = .floating
        #if !BUBBLE_UI_TEST_HOST
        companion.refreshAccessibility()
        #endif
    }
    func applicationDidResignActive(_ note: Notification) { preferencesWindow?.level = .normal }

    func applicationDidFinishLaunching(_ note: Notification) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        log.note("app started version=\(version) accessibility=\(ForegroundTitleReader.authorized)")
        sessionProbe = session.$phase.removeDuplicates().sink { [log] phase in log.note("chat phase=\(phase)") }
        themeSubscription = prefs.$value.map(\.theme).removeDuplicates().sink { theme in
            switch theme {
            case .system: NSApp.appearance = nil // inherit macOS, including automatic day/night changes
            case .light: NSApp.appearance = NSAppearance(named: .aqua)
            case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
            }
        }
        NSApp.setActivationPolicy(.regular)
        // @Published replays the saved choice at launch as well as live changes. Never modify the signed app.
        iconSubscription = prefs.$value.map(\.appIcon).removeDuplicates().sink { [log] style in
            let icon = style.artwork
            NSApp.applicationIconImage = icon ?? AppIconStyle.cool.artwork
            NSApp.dockTile.display()
            log.note(icon == nil ? "app dock_icon=bundle_icon_unavailable" : "app dock_icon=applied")
        }
        _ = bubbles
        let menu = NSMenu(), edit = NSMenu(title: "编辑"), editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        for (title, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let appItem = NSMenuItem(), appMenu = NSMenu(title: "Bubble Chat")
        let pref = appMenu.addItem(withTitle: "设置…", action: #selector(settings), keyEquivalent: ","); pref.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "关闭窗口", action: #selector(closeKeyWindow(_:)), keyEquivalent: "w").target = self
        appMenu.addItem(.separator()); appMenu.addItem(withTitle: "退出 Bubble Chat", action: #selector(quit), keyEquivalent: "q").target = self
        menu.addItem(appItem); appItem.submenu = appMenu; menu.addItem(editItem); editItem.submenu = edit; NSApp.mainMenu = menu
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = BubbleMark.template
        statusItem.button?.imagePosition = .imageOnly
        if let button = statusItem.button {
            let shine = BubbleMark.UnreadShine(button: button)
            button.addSubview(shine); statusUnreadShine = shine
        }
        let actions = statusMenu
        for (title, selector) in [("显示 / 隐藏聊天", #selector(toggle)), ("设置…", #selector(settings)), ("诊断日志…", #selector(openDiagnostics)), ("打开配置目录", #selector(openConfig)), ("退出 Bubble Chat", #selector(quit))] {
            if selector == #selector(settings) || selector == #selector(quit) { actions.addItem(.separator()) }
            let item = actions.addItem(withTitle: title, action: selector, keyEquivalent: ""); item.target = self
        }
        configureStatusMenu(actions)

        panel = ChatPanel(contentRect: NSRect(origin: .zero, size: ChatWindowSizing.minimum))
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.isReleasedWhenClosed = false
        panel.title = "Bubble Chat"; panel.setAccessibilityIdentifier("chat.window")
        let chatHost = NSHostingView(rootView: ChatOverlay(chat: session, activity: activity, prefs: prefs, composer: composer, didReveal: { [weak self] in self?.didReveal($0) }, rssHistory: { [rss] in AnyView(RSSHistoryView(rss: rss)) }, settings: { [weak self] in self?.settings() }, close: { [weak self] in self?.panel.performClose(nil) }))
        chatHost.sizingOptions = [] // ChatPanel owns the layout minimum, not the current page.
        panel.installContent(chatHost)
        session.$approval.compactMap { $0 }.sink { [weak self] _ in
            guard let self, !self.quitting else { return }
            // Voice turns can be waiting for approval with the chat window closed.
            if !self.panel.isVisible { self.show() }
        }.store(in: &unreadObservers)
        watchUnread()
        chatShortcut.start()
        // Do not activate or order the chat panel on screen during launch.
        #if BUBBLE_UI_TEST_HOST
        if ProcessInfo.processInfo.arguments.contains("--test-disk-review") { monitors.start() }
        #else
        _ = updates // Start the persisted update schedule even if Settings is never opened.
        session.connect(); monitors.start(); companion.start(); voice.start(); rss.start()
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        #endif
    }
    private func configureStatusMenu(_ menu: NSMenu) {
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) {
            let presentation = ExpandedStatusMenu(menu: menu) { [log] event in log.note("status_menu \(event)") }
            presentation.install(on: statusItem)
            statusMenuPresentation = presentation
            log.note("status_menu mode=expanded_interface")
            return
        }
        #endif
        StatusMenuPlacement.attach(menu, to: statusItem)
        log.note("status_menu mode=native")
    }

    func show() {
        guard !quitting, !(panel.isVisible && panel.isKeyWindow), openingChat == nil else { return }
        openingChat = Task { [weak self] in
            guard let self else { return }
            let frame = await ChatWindowPlacement.openingFrame(size: panel.frame.size, excludingPanel: panel.windowNumber)
            guard !Task.isCancelled else { return }
            openingChat = nil
            if let frame { panel.setFrame(frame, display: false) }
            presentChat()
        }
    }

    private func presentChat() {
        pendingReveal = !unread.entries.isEmpty
        composer.reveal = nil; composer.revealedKey = nil; composer.showingSessions = false
        composer.revealingUnread = pendingReveal; composer.pinsUnreadPosition = false
        composer.browsingFromGuide = false; composer.guideHover = nil
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        panel.orderFrontRegardless(); panel.makeKeyAndOrderFront(nil)
        locateUnread()
        if !composer.showingActivity && !composer.showingRSS { composer.requestFocus() }
    }
    @objc func toggle() {
        if panel.isVisible || openingChat != nil {
            openingChat?.cancel(); openingChat = nil; panel.performClose(nil)
        } else { show() }
    }
    private var closableKeyWindow: NSWindow? {
        guard let window = NSApp.keyWindow, window.isVisible, !window.isSheet, window.attachedSheet == nil,
              window === panel || window.styleMask.contains(.closable) else { return nil }
        return window
    }
    @objc private func closeKeyWindow(_ sender: Any?) { closableKeyWindow?.performClose(sender) }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(closeKeyWindow(_:)) { return closableKeyWindow != nil }
        return true
    }
    @objc func openDiagnostics() {
        if diagnosticsWindow == nil {
            let view = DiagnosticsView(log: log, testBubble: { [weak self] in self?.companion.preview() },
                                       testAgent: { [weak self] in self?.companion.testAgent() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.titled, .closable, .resizable]
            window.title = "Bubble Chat 诊断日志"; window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 630, height: 300)
            window.setContentSize(NSSize(width: 780, height: 430)); window.center()
            window.level = .floating; diagnosticsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true); diagnosticsWindow?.makeKeyAndOrderFront(nil)
    }
    @objc func openConfig() { NSWorkspace.shared.open(session.root) }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { show(); return true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitting else { return .terminateLater }; quitting = true
        log.note("app stopping")
        openingChat?.cancel(); chatShortcut.stop()
        voice.stop(); companion.stop(); monitors.stop(); rss.stop(); selectionReview.close()
        _ = settingsConnection?.applyEdits()
        settingsConnection?.cancelCodexLogin()
        session.close { DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) } }
        return .terminateLater
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
