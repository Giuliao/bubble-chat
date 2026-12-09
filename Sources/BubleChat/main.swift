import AppKit
import SwiftUI
import ChatCore
import BubbleDesktop

final class ChatPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { orderOut(sender) }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let session = ChatSession()
    var panel: ChatPanel!, statusItem: NSStatusItem!
    private let statusMenu = NSMenu()
    private var trackingStatusMenu = false
    private var quitting = false
    lazy var prefs = BubblePreferences(root: session.root)
    lazy var bubbles = BubblePresenter(prefs: prefs, session: session)
    lazy var activity = ActivityHistory(root: session.root)
    lazy var monitors = MonitorCoordinator(root: session.root, show: { [weak self] in self?.deliver($0, from: .monitor) })
    lazy var companion = Companion(chat: session, show: { [weak self] in self?.deliver($0, from: .conversation) },
                                  preview: { [weak self] in self?.bubbles.showMonitorAlert($0) })
    private func deliver(_ text: String, from source: ActivityMessage.Source) {
        activity.record(text, source: source)
        bubbles.showMonitorAlert(text)
    }
    lazy var selectionReview = SelectionReview(root: session.root)
    private var preferencesWindow: NSWindow?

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
            let view = AllSettings(prefs: prefs, monitor: monitors, companion: companion, connection: ConnectionDraft(root: session.root),
                                   preview: { [weak self] in self?.bubbles.preview() }, openFolder: { [weak self] in self?.openConfig() })
            let host = NSHostingController(rootView: view)
            host.sizingOptions = []
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]; window.title = "Buble Chat 设置"; window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 640, height: 360)
            let room = (panel?.screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 1100, height: 800)
            window.setContentSize(NSSize(width: min(800, room.width - 30), height: min(480, room.height - 64)))
            window.level = .floating; window.center(); preferencesWindow = window
        }
        NSApp.activate(ignoringOtherApps: true); preferencesWindow?.makeKeyAndOrderFront(nil)
    }
    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.regular)
        if let icon = NSImage(systemSymbolName: "bubble.left.and.bubble.right.fill", accessibilityDescription: "Buble Chat")?.withSymbolConfiguration(.init(pointSize: 94, weight: .medium)) {
            let tile = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
                NSColor(calibratedRed: 0.12, green: 0.20, blue: 0.20, alpha: 1).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 5, dy: 5), xRadius: 26, yRadius: 26).fill()
                let symbol = icon.withSymbolConfiguration(.init(paletteColors: [.systemMint])) ?? icon
                symbol.draw(in: rect.insetBy(dx: 23, dy: 28)); return true
            }
            NSApp.applicationIconImage = tile
        }
        _ = bubbles
        let menu = NSMenu(), edit = NSMenu(title: "编辑"), editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        for (title, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let appItem = NSMenuItem(), appMenu = NSMenu(title: "Buble Chat")
        let pref = appMenu.addItem(withTitle: "设置…", action: #selector(settings), keyEquivalent: ","); pref.target = self
        appMenu.addItem(.separator()); appMenu.addItem(withTitle: "退出 Buble Chat", action: #selector(quit), keyEquivalent: "q").target = self
        menu.addItem(appItem); appItem.submenu = appMenu; menu.addItem(editItem); editItem.submenu = edit; NSApp.mainMenu = menu
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "bubble.left.and.bubble.right", accessibilityDescription: "Buble Chat")
        statusItem.button?.toolTip = "Buble Chat"
        let actions = statusMenu
        for (title, selector) in [("显示 / 隐藏聊天", #selector(toggle)), ("设置…", #selector(settings)), ("打开配置目录", #selector(openConfig)), ("退出 Buble Chat", #selector(quit))] {
            let item = actions.addItem(withTitle: title, action: selector, keyEquivalent: ""); item.target = self
        }
        _ = StatusMenuPlacement.prepare(statusMenu)
        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.image?.isTemplate = true
            button.target = self; button.action = #selector(openStatusMenu(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        panel = ChatPanel(contentRect: NSRect(x: max(screen.minX, screen.maxX - 408), y: screen.minY + 22, width: 386, height: 280), styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isFloatingPanel = true; panel.level = .floating; panel.hidesOnDeactivate = false
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.isReleasedWhenClosed = false
        panel.title = "Buble Chat"; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: ChatOverlay(chat: session, activity: activity, settings: { [weak self] in self?.settings() }, hide: { [weak self] in self?.panel.orderOut(nil) }))
        // Do not activate or order the chat panel on screen during launch.
        session.connect(); monitors.start(); companion.start()
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.quitting, !ForegroundTitleReader.authorized else { return }
            ForegroundTitleReader.requestAuthorization()
        }
    }
    @objc private func openStatusMenu(_ button: NSStatusBarButton) {
        guard !trackingStatusMenu, let window = button.window else { return }
        button.layoutSubtreeIfNeeded()
        let reported = window.convertToScreen(button.convert(button.bounds, to: nil))
        let event = NSApp.currentEvent
        let isPress = event?.type == .leftMouseDown || event?.type == .rightMouseDown
        let pointer = isPress ? NSEvent.mouseLocation : nil
        var localHit: CGPoint?
        if isPress, let event, event.window === window {
            let point = button.convert(event.locationInWindow, from: nil)
            localHit = CGPoint(x: point.x - button.bounds.minX,
                               y: button.isFlipped ? button.bounds.maxY - point.y : point.y - button.bounds.minY)
        }
        let rect = StatusMenuPlacement.resolveButton(reported: reported, pointer: pointer, localHit: localHit)
        let displayPoint = pointer ?? CGPoint(x: rect.midX, y: rect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(displayPoint) } ?? window.screen
        guard let screen else { return }
        let width = StatusMenuPlacement.prepare(statusMenu)
        let anchor = StatusMenuPlacement.anchor(button: rect, menuWidth: width, usable: screen.visibleFrame, rtl: NSApp.userInterfaceLayoutDirection == .rightToLeft)
        trackingStatusMenu = true; button.highlight(true)
        defer { button.highlight(false); trackingStatusMenu = false }
        statusMenu.popUp(positioning: nil, at: anchor, in: nil)
    }
    func show() {
        NSApp.activate(ignoringOtherApps: true); panel.alphaValue = 0; panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in context.duration = 0.15; panel.animator().alphaValue = 1 }
    }
    @objc func toggle() { if panel.isVisible { panel.orderOut(nil) } else { show() } }
    @objc func openConfig() { NSWorkspace.shared.open(session.root) }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { show(); return true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !quitting else { return .terminateLater }; quitting = true
        companion.stop(); monitors.stop(); selectionReview.close()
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
