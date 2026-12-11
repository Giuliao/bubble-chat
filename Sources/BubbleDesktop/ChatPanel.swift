import AppKit

/// Owns movement and minimum geometry for the borderless chat window, independently of SwiftUI.
@MainActor public final class ChatPanel: NSPanel, NSWindowDelegate {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public init(contentRect: NSRect) {
        super.init(contentRect: ChatWindowSizing.clampedFrame(contentRect),
                   styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        delegate = self
        contentMinSize = ChatWindowSizing.minimum
    }

    public func installContent(_ view: NSView) {
        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        let minimum = ChatWindowSizing.minimum
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            view.widthAnchor.constraint(greaterThanOrEqualToConstant: minimum.width),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: minimum.height)
        ])
        contentView = container
        contentMinSize = minimum
    }

    // Native edge drags and callers such as the custom corner grip share the same minimum.
    public func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        ChatWindowSizing.clampedSize(frameSize)
    }

    public override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(ChatWindowSizing.clampedFrame(frameRect), display: flag)
    }

    public override func setFrame(_ frameRect: NSRect, display flag: Bool, animate animateFlag: Bool) {
        super.setFrame(ChatWindowSizing.clampedFrame(frameRect), display: flag, animate: animateFlag)
    }

    public override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.window === self,
           ChatWindowSizing.canDragTitle(at: event.locationInWindow, in: frame.size) {
            if !isKeyWindow { makeKey() }
            performDrag(with: event)
            return
        }
        super.sendEvent(event)
    }

    // Keep the view and its draft for reopening; borderless windows don't have a standard close button.
    public override func performClose(_ sender: Any?) { orderOut(sender) }
    public override func cancelOperation(_ sender: Any?) { performClose(sender) }
}
