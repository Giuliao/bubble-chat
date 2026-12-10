import AppKit

#if compiler(>=6.4)
/// On macOS 27 the system tracks the status-item interaction. The surface itself
/// is an overlay eligible to join the frontmost app's full-screen Space.
@available(macOS 27.0, *)
@MainActor public final class ExpandedStatusMenu: NSObject, @preconcurrency NSStatusItemExpandedInterfaceDelegate {
    private final class MenuPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        var onCancel: (() -> Void)?
        override func cancelOperation(_ sender: Any?) { onCancel?() }
    }

    private let menu: NSMenu
    private let trace: (String) -> Void
    private var tracking: NSStatusItemExpandedInterfaceSession?
    private var localEvents: Any?
    private var buttons: [NSButton] = []
    private lazy var panel: MenuPanel = {
        let panel = MenuPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.level = .popUpMenu
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.onCancel = { [weak self] in self?.dismiss() }
        return panel
    }()

    public init(menu: NSMenu, trace: @escaping (String) -> Void = { _ in }) {
        self.menu = menu; self.trace = trace
    }

    public func install(on item: NSStatusItem) {
        StatusMenuPlacement.prepare(menu)
        item.menu = nil
        item.expandedInterfaceDelegate = self
    }

    public func statusItem(_ item: NSStatusItem, didBegin session: NSStatusItemExpandedInterfaceSession) {
        trace("begin")
        guard let button = item.button, let host = button.window else { trace("missing_anchor"); session.cancel(); return }
        let reported = host.convertToScreen(button.convert(button.bounds, to: nil))
        let event = NSApp.currentEvent?.type
        let isClick = event == .leftMouseDown || event == .leftMouseUp || event == .rightMouseDown || event == .rightMouseUp
        let point = isClick ? NSEvent.mouseLocation : nil
        let reference = point ?? CGPoint(x: reported.midX, y: reported.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(reference) }) ?? host.screen else {
            trace("missing_screen"); session.cancel(); return
        }
        tracking = session
        menu.update()
        let width = min(max(1, screen.visibleFrame.width - 8), max(menu.minimumWidth, 172))
        let height = CGFloat(menu.items.count) * 25 + 12
        let frame = StatusMenuPlacement.overlayFrame(icon: reported, click: point, size: CGSize(width: width, height: height), screen: screen.frame, usable: screen.visibleFrame)
        panel.contentView = makeContent(size: frame.size)
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(buttons.first)
        trace("ordered visible=\(panel.isVisible) active_space=\(panel.isOnActiveSpace)")
        if localEvents == nil {
            localEvents = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                let handled = MainActor.assumeIsolated {
                    guard let self, self.tracking != nil else { return false }
                    if event.type != .keyDown {
                        if event.window !== self.panel && event.window !== host { self.dismiss() }
                        return false
                    }
                    guard event.window === self.panel else { return false }
                    switch event.keyCode {
                    case 53: self.dismiss() // Escape
                    case 125: self.moveFocus(1)
                    case 126: self.moveFocus(-1)
                    case 36, 76, 49: // Return, keypad Enter, Space
                        (self.panel.firstResponder as? NSButton)?.performClick(nil)
                    default: return false
                    }
                    return true
                }
                return handled ? nil : event
            }
        }
    }

    public func statusItemDidEndExpandedInterfaceSession(_ item: NSStatusItem, animated: Bool) {
        trace("end")
        closePanel()
    }

    public func dismiss() {
        guard let session = tracking else { return }
        closePanel()
        session.cancel()
    }

    private func closePanel() {
        guard tracking != nil else { return }
        tracking = nil
        if let localEvents { NSEvent.removeMonitor(localEvents); self.localEvents = nil }
        panel.orderOut(nil)
    }

    private func moveFocus(_ direction: Int) {
        let enabled = buttons.filter(\.isEnabled)
        guard !enabled.isEmpty else { return }
        let old = enabled.firstIndex { $0 === panel.firstResponder } ?? (direction > 0 ? -1 : 0)
        panel.makeFirstResponder(enabled[(old + direction + enabled.count) % enabled.count])
    }

    private func makeContent(size: CGSize) -> NSView {
        let background = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        background.material = .menu; background.blendingMode = .behindWindow; background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 10; background.layer?.masksToBounds = true
        buttons = menu.items.enumerated().map { index, item in
            let row = NSButton(title: item.title, target: self, action: #selector(choose(_:)))
            row.bezelStyle = .inline; row.alignment = .left; row.font = .menuFont(ofSize: 0)
            row.isEnabled = item.isEnabled; row.tag = index
            row.frame = CGRect(x: 6, y: size.height - CGFloat(index + 1) * 25 - 6, width: size.width - 12, height: 25)
            background.addSubview(row)
            return row
        }
        return background
    }

    @objc private func choose(_ sender: NSButton) {
        guard tracking != nil, let item = menu.item(at: sender.tag), item.isEnabled, let action = item.action else { return }
        dismiss()
        // Closing the tracked interface first prevents the menu from stealing focus back.
        DispatchQueue.main.async { NSApp.sendAction(action, to: item.target, from: item) }
    }
}
#endif
