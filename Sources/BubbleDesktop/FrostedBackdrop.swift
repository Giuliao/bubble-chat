import AppKit
import SwiftUI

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

    private var cornerRadius: CGFloat?
    private var strength: Double?
    public func configure(cornerRadius: CGFloat, strength: Double) {
        guard self.cornerRadius != cornerRadius || self.strength != strength else { return }
        self.cornerRadius = cornerRadius
        self.strength = strength
        maskImage = Self.roundedMask(radius: cornerRadius, strength: strength)
    }

    static func roundedMask(radius: CGFloat, strength: Double = 1) -> NSImage {
        // AppKit owns the blur kernel. Mask only its material to mix it with the clear backdrop;
        // view alpha remains independent for the bubble's arrival and fade animations.
        // Stretch the center without scaling the corners of the native effect.
        let side = 2 * ceil(radius) + 2
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor(white: 1, alpha: strength).setFill()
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

public struct FrostedBackground: NSViewRepresentable {
    private let cornerRadius: CGFloat
    private let strength: Double

    public init(cornerRadius: CGFloat, strength: Double) {
        self.cornerRadius = cornerRadius
        self.strength = strength
    }

    public func makeNSView(context: Context) -> FrostedBackdrop { FrostedBackdrop() }
    public func updateNSView(_ view: FrostedBackdrop, context: Context) {
        view.configure(cornerRadius: cornerRadius, strength: strength)
    }
}
