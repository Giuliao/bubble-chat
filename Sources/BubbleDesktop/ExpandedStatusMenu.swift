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

    @MainActor final class MenuRow: NSButton {
        var onHover: ((MenuRow) -> Void)?
        var hovered = false { didSet { needsDisplay = true } }
        var keyboardSelected = false { didSet { needsDisplay = true } }
        private var hoverArea: NSTrackingArea?
        override var acceptsFirstResponder: Bool { isEnabled }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverArea { removeTrackingArea(hoverArea) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area); hoverArea = area
        }
        override func mouseEntered(with event: NSEvent) {
            guard isEnabled else { return }
            onHover?(self)
        }
        override func mouseExited(with event: NSEvent) { hovered = false }

        override func draw(_ dirtyRect: NSRect) {
            let selected = isEnabled && (hovered || keyboardSelected)
            if selected {
                NSColor.selectedContentBackgroundColor.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
            }
            let textColor: NSColor = isEnabled ? (selected ? .alternateSelectedControlTextColor : .labelColor) : .disabledControlTextColor
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let text = NSAttributedString(string: title, attributes: [.font: font ?? NSFont.menuFont(ofSize: 0), .foregroundColor: textColor, .paragraphStyle: style])
            let height = ceil(text.size().height)
            text.draw(in: CGRect(x: 10, y: floor((bounds.height - height) / 2), width: max(0, bounds.width - 20), height: height))
        }
    }

    private static let rowHeight: CGFloat = 25
    private static let separatorHeight: CGFloat = 9
    private static let outerPadding: CGFloat = 6
    private static let cornerRadius: CGFloat = 12
    private let menu: NSMenu
    private let trace: (String) -> Void
    private var tracking: NSStatusItemExpandedInterfaceSession?
    private var localEvents: Any?, outsideClicks: Any?
    private var suppressedClick: TimeInterval?
    private var openedAt: TimeInterval = 0
    private var buttons: [MenuRow] = []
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
        let event = NSApp.currentEvent
        if let last = suppressedClick, let event {
            let elapsed = event.timestamp - last
            let sameDown = (event.type == .leftMouseDown || event.type == .rightMouseDown) && elapsed == 0
            let sameUp = (event.type == .leftMouseUp || event.type == .rightMouseUp) && (0...0.35).contains(elapsed) && event.clickCount > 0
            suppressedClick = nil
            if sameDown || sameUp { trace("toggle_reentry_ignored"); session.cancel(); return }
        }
        if let old = tracking {
            closePanel()
            if old !== session { old.cancel() }
            session.cancel()
            return
        }
        guard let button = item.button, let host = button.window else { trace("missing_anchor"); session.cancel(); return }
        let reported = host.convertToScreen(button.convert(button.bounds, to: nil))
        let type = event?.type
        let isClick = type == .leftMouseDown || type == .leftMouseUp || type == .rightMouseDown || type == .rightMouseUp
        let eventPoint = isClick && (event?.window === host || event?.window == nil) ? event?.cgEvent?.unflippedLocation : nil
        let screens = NSScreen.screens
        let point = StatusMenuPlacement.openingPoint(event: eventPoint, cursor: NSEvent.mouseLocation,
                                                    keyboard: type == .keyDown || type == .keyUp, screens: screens.map(\.frame),
                                                    barHeight: max(reported.height, NSStatusBar.system.thickness) + 6)
        let reference = point ?? CGPoint(x: reported.midX, y: reported.midY)
        let anchor = point == nil ? "status_item" : (point == eventPoint ? "click_event" : "menu_bar_cursor")
        guard let screen = screens.first(where: { $0.frame.contains(reference) }) ?? host.screen else {
            trace("missing_screen"); session.cancel(); return
        }
        tracking = session
        openedAt = isClick ? (event?.timestamp ?? ProcessInfo.processInfo.systemUptime) : ProcessInfo.processInfo.systemUptime
        let hitFrame = StatusMenuPlacement.hitFrame(icon: reported, click: point)
        let clickMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        menu.update()
        let width = min(max(1, screen.visibleFrame.width - 8), max(menu.minimumWidth, 172))
        let height = Self.contentHeight(for: menu)
        let frame = StatusMenuPlacement.overlayFrame(icon: reported, click: point, size: CGSize(width: width, height: height), screen: screen.frame, usable: screen.visibleFrame)
        panel.contentView = makeContent(size: frame.size)
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(buttons.first)
        trace("ordered visible=\(panel.isVisible) active_space=\(panel.isOnActiveSpace) anchor=\(anchor)")
        if localEvents == nil {
            localEvents = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                let handled = MainActor.assumeIsolated {
                    guard let self, self.tracking != nil else { return false }
                    if event.type != .keyDown {
                        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                        if event.window !== self.panel, hitFrame.contains(point), event.timestamp > self.openedAt {
                            self.suppressedClick = event.timestamp
                            self.trace("toggle_close"); self.dismiss()
                            return true
                        }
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
        // Menu-bar and other-app clicks can bypass our local monitor in a full-screen Space.
        // Observe mouse downs only while this particular menu is open; no event tap or key monitoring.
        if outsideClicks == nil {
            outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: clickMask) { [weak self, weak session] event in
                MainActor.assumeIsolated {
                    guard let self, let session, self.tracking === session,
                          event.timestamp > self.openedAt else { return }
                    let point = NSEvent.mouseLocation
                    guard !self.panel.frame.contains(point) else { return }
                    if hitFrame.contains(point) {
                        self.suppressedClick = event.timestamp
                        self.trace("toggle_close")
                    }
                    self.dismiss()
                }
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
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks); self.outsideClicks = nil }
        panel.orderOut(nil)
    }

    private func moveFocus(_ direction: Int) {
        let enabled = buttons.filter(\.isEnabled)
        guard !enabled.isEmpty else { return }
        let old = enabled.firstIndex { $0.keyboardSelected || $0.hovered }
        let index = old.map { ($0 + direction + enabled.count) % enabled.count } ?? (direction > 0 ? 0 : enabled.count - 1)
        let row = enabled[index]
        for button in buttons { button.hovered = false; button.keyboardSelected = button === row }
        panel.makeFirstResponder(row)
    }

    static func contentHeight(for menu: NSMenu) -> CGFloat {
        visibleItems(in: menu).reduce(2 * outerPadding) { $0 + ($1.element.isSeparatorItem ? separatorHeight : rowHeight) }
    }

    private static func visibleItems(in menu: NSMenu) -> [(offset: Int, element: NSMenuItem)] {
        menu.items.enumerated().filter { !$0.element.isHidden }
    }

    func makeContent(size: CGSize) -> NSView {
        let background = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        background.material = .menu; background.blendingMode = .behindWindow; background.state = .active
        // Behind-window material is composited by AppKit; layer clipping alone can leave square corners.
        background.maskImage = FrostedBackdrop.roundedMask(radius: Self.cornerRadius)
        background.wantsLayer = true
        background.layer?.cornerRadius = Self.cornerRadius; background.layer?.masksToBounds = true
        buttons.removeAll(keepingCapacity: true)
        var y = size.height - Self.outerPadding
        for (index, item) in Self.visibleItems(in: menu) {
            if item.isSeparatorItem {
                y -= Self.separatorHeight
                let rule = NSBox(frame: CGRect(x: 16, y: y + 4, width: max(1, size.width - 32), height: 1))
                rule.boxType = .separator
                rule.setAccessibilityElement(false)
                background.addSubview(rule)
                continue
            }
            y -= Self.rowHeight
            let row = MenuRow(title: item.title, target: self, action: #selector(choose(_:)))
            row.isBordered = false; row.focusRingType = .none
            row.font = .menuFont(ofSize: 0); row.isEnabled = item.isEnabled; row.tag = index
            row.frame = CGRect(x: 6, y: y, width: max(1, size.width - 12), height: Self.rowHeight)
            row.onHover = { [weak self] row in
                guard let self else { return }
                for button in self.buttons { button.keyboardSelected = false; button.hovered = button === row }
                self.panel.makeFirstResponder(row)
            }
            background.addSubview(row)
            buttons.append(row)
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
