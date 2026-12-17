import AppKit

/// A native compositor-backed surface. No screen capture, no software blur.
@MainActor public final class FrostedBackdrop: NSVisualEffectView {
    public init() {
        super.init(frame: .zero)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        isEmphasized = false
    }

    public required init?(coder: NSCoder) { nil }

    private var radius: CGFloat?
    public func roundCorners(_ radius: CGFloat) {
        guard self.radius != radius else { return }
        self.radius = radius
        maskImage = Self.roundedMask(radius: radius)
    }

    static func roundedMask(radius: CGFloat) -> NSImage {
        // Stretch the center without scaling the corners of the native effect.
        let side = 2 * ceil(radius) + 2
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        let cap = ceil(radius)
        mask.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
        mask.resizingMode = .stretch
        return mask
    }

    public override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
