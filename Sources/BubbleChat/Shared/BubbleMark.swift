import AppKit

/// Two rising soap bubbles. The monochrome small-size variant follows the silhouette rather than shrinking the artwork.
@MainActor enum BubbleMark {
    private static let glyphSize = NSSize(width: 18, height: 18)

    static let template = makeTemplate(drawShine: true)
    private static let outlineTemplate = makeTemplate(drawShine: false)

    private static func makeTemplate(drawShine: Bool) -> NSImage {
        let image = NSImage(size: glyphSize, flipped: false) { _ in
            NSColor.black.setStroke()
            let main = NSBezierPath(ovalIn: NSRect(x: 1.4, y: 1.65, width: 11.2, height: 11.2))
            main.lineWidth = 1.55; main.stroke()
            let small = NSBezierPath(ovalIn: NSRect(x: 12.1, y: 12.25, width: 4.65, height: 4.65))
            small.lineWidth = 1.4; small.stroke()
            if drawShine { strokeShine(at: .zero, width: 1.25, color: .black) }
            return true
        }
        image.isTemplate = true; image.accessibilityDescription = "Bubble Chat"
        return image
    }

    private static func strokeShine(at origin: NSPoint, width: CGFloat, color: NSColor) {
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: origin.x + x, y: origin.y + y) }
        let shine = NSBezierPath()
        shine.move(to: point(3.95, 8.35))
        shine.curve(to: point(6.05, 10.35), controlPoint1: point(4.2, 9.35), controlPoint2: point(5.05, 10.05))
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
