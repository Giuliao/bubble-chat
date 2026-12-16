import AppKit

/// Owns movement and resize events for the borderless chat window, independently of SwiftUI.
@MainActor public final class ChatPanel: NSPanel, NSWindowDelegate {
    private struct ResizeDrag {
        let edge: ChatWindowSizing.ResizeEdge
        let pointer: CGPoint
        let frame: CGRect
    }
    private var resizeDrag: ResizeDrag?

    private final class Content: NSView {
        override func resetCursorRects() {
            super.resetCursorRects()
            for edge in ChatWindowSizing.ResizeEdge.allCases {
                addCursorRect(edge.rect(in: bounds), cursor: ChatResizeCursor.forEdge(edge))
            }
        }
    }

    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public init(contentRect: NSRect) {
        // Native resizing owns its cursor at the border even when a view provides one.
        // Handle resizing here so the pointer is the same over glass and across the edge.
        super.init(contentRect: ChatWindowSizing.clampedFrame(contentRect),
                   styleMask: .borderless, backing: .buffered, defer: false)
        delegate = self
        contentMinSize = ChatWindowSizing.minimum
    }

    public func installContent(_ view: NSView) {
        let container = Content(frame: NSRect(origin: .zero, size: frame.size))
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
        if event.type == .leftMouseDragged, let drag = resizeDrag {
            let pointer = convertPoint(toScreen: event.locationInWindow)
            let delta = CGPoint(x: pointer.x - drag.pointer.x, y: pointer.y - drag.pointer.y)
            setFrame(drag.edge.resized(drag.frame, by: delta), display: true)
            ChatResizeCursor.forEdge(drag.edge).set()
            return
        }
        if event.type == .leftMouseUp, resizeDrag != nil {
            resizeDrag = nil
            let pointer = event.locationInWindow
            if let bounds = contentView?.bounds,
               let edge = ChatWindowSizing.resizeEdge(at: pointer, in: bounds) {
                ChatResizeCursor.forEdge(edge).set()
            } else {
                NSCursor.arrow.set()
            }
            return
        }
        if event.type == .leftMouseDown, event.window === self {
            let point = event.locationInWindow
            if event.clickCount == 1, let bounds = contentView?.bounds,
               let edge = ChatWindowSizing.resizeEdge(at: point, in: bounds) {
                if !isKeyWindow { makeKey() }
                resizeDrag = ResizeDrag(edge: edge, pointer: convertPoint(toScreen: point), frame: frame)
                ChatResizeCursor.forEdge(edge).set()
                return
            }
            if ChatWindowSizing.canDragTitle(at: point, in: frame.size) {
                if !isKeyWindow { makeKey() }
                performDrag(with: event)
                return
            }
        }
        super.sendEvent(event)
    }

    // Keep the view and its draft for reopening; borderless windows don't have a standard close button.
    public override func performClose(_ sender: Any?) {
        if resizeDrag != nil { resizeDrag = nil; NSCursor.arrow.set() }
        orderOut(sender)
    }
    public override func cancelOperation(_ sender: Any?) { performClose(sender) }
}
