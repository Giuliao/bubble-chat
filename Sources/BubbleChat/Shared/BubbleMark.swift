import AppKit

/// Two bubbles rise from small to large, matching the Dock artwork.
@MainActor enum BubbleMark {
    private static let glyphSize = NSSize(width: 18, height: 18)

    static let template = makeTemplate(drawShine: true)
    private static let outlineTemplate = makeTemplate(drawShine: false)

    private static func makeTemplate(drawShine: Bool) -> NSImage {
        let image = NSImage(size: glyphSize, flipped: false) { _ in
            NSColor.black.setStroke()
            let small = NSBezierPath(ovalIn: NSRect(x: 1.05, y: 1.25, width: 5.8, height: 5.8))
            small.lineWidth = 1.4; small.stroke()
            let large = NSBezierPath(ovalIn: NSRect(x: 6.7, y: 7.0, width: 10.1, height: 10.1))
            large.lineWidth = 1.6; large.stroke()
            if drawShine { strokeShine(at: .zero, width: 1.25, color: .black) }
            return true
        }
        image.isTemplate = true; image.accessibilityDescription = "Bubble Chat"
        return image
    }

    private static func strokeShine(at origin: NSPoint, width: CGFloat, color: NSColor) {
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: origin.x + x, y: origin.y + y) }
        let shine = NSBezierPath()
        shine.move(to: point(9.95, 13.05))
        shine.curve(to: point(11.45, 14.5), controlPoint1: point(10.2, 13.8), controlPoint2: point(10.8, 14.3))
        shine.lineWidth = width; shine.lineCapStyle = .round
        color.setStroke(); shine.stroke()
    }

    // Keep system tinting for the outlines; draw the replacement shine in its original position.
    final class UnreadShine: NSView {
        init(button: NSStatusBarButton) {
            super.init(frame: button.bounds)
            autoresizingMask = [.width, .height]
            isHidden = true
            setAccessibilityElement(false)
        }
        required init?(coder: NSCoder) { nil }

        func setUnread(_ unread: Bool) {
            guard let button = superview as? NSStatusBarButton else { return }
            button.image = unread ? BubbleMark.outlineTemplate : BubbleMark.template
            isHidden = !unread
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard let button = superview as? NSStatusBarButton else { return }
            let size = BubbleMark.glyphSize
            let reported = button.cell?.imageRect(forBounds: button.bounds) ?? .zero
            let placement = reported.isEmpty ? button.bounds : reported
            let image = convert(placement, from: button)
            let origin = NSPoint(x: image.midX - size.width / 2, y: image.midY - size.height / 2)
            BubbleMark.strokeShine(at: origin, width: 1.8, color: .systemRed)
        }
    }
}
