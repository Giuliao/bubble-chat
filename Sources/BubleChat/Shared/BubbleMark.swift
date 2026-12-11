import AppKit

/// Two rising soap bubbles. The monochrome small-size variant follows the silhouette rather than shrinking the artwork.
@MainActor enum BubbleMark {
    private static let glyphSize = NSSize(width: 18, height: 18)
    private static let smallBubble = NSRect(x: 12.1, y: 12.25, width: 4.65, height: 4.65)

    static let template: NSImage = {
        let image = NSImage(size: glyphSize, flipped: false) { _ in
            NSColor.black.setStroke()
            let main = NSBezierPath(ovalIn: NSRect(x: 1.4, y: 1.65, width: 11.2, height: 11.2))
            main.lineWidth = 1.55; main.stroke()
            let small = NSBezierPath(ovalIn: smallBubble)
            small.lineWidth = 1.4; small.stroke()
            let shine = NSBezierPath()
            shine.move(to: NSPoint(x: 3.95, y: 8.35))
            shine.curve(to: NSPoint(x: 6.05, y: 10.35), controlPoint1: NSPoint(x: 4.2, y: 9.35), controlPoint2: NSPoint(x: 5.05, y: 10.05))
            shine.lineWidth = 1.25; shine.lineCapStyle = .round; shine.stroke()
            return true
        }
        image.isTemplate = true; image.accessibilityDescription = "Buble Chat"
        return image
    }()

    // Use the button's own image placement, but draw separately so the red arc isn't tinted as a template.
    final class UnreadArc: NSView {
        init(button: NSStatusBarButton) {
            super.init(frame: button.bounds)
            autoresizingMask = [.width, .height]
            isHidden = true
            setAccessibilityElement(false)
        }
        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            guard let button = superview as? NSStatusBarButton else { return }
            let size = BubbleMark.glyphSize
            let reported = button.cell?.imageRect(forBounds: button.bounds) ?? .zero
            let placement = reported.isEmpty ? button.bounds : reported
            let image = convert(placement, from: button)
            let origin = NSPoint(x: image.midX - size.width / 2, y: image.midY - size.height / 2)
            let smallBubble = BubbleMark.smallBubble
            let center = NSPoint(x: origin.x + smallBubble.midX, y: origin.y + smallBubble.midY)
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: 4.4, startAngle: -66, endAngle: 38)
            arc.lineWidth = 1.55; arc.lineCapStyle = .round
            NSColor.systemRed.setStroke()
            arc.stroke()
        }
    }

    static func dockIcon(_ icon: NSImage, unread: Bool) -> NSImage {
        guard unread else { return icon }
        return NSImage(size: icon.size, flipped: false) { rect in
            icon.draw(in: rect)
            let d = rect.width * 0.18
            let dot = CGRect(x: rect.maxX - d - rect.width * 0.12, y: rect.maxY - d - rect.height * 0.12, width: d, height: d)
            NSColor.white.setFill(); NSBezierPath(ovalIn: dot.insetBy(dx: -d * 0.12, dy: -d * 0.12)).fill()
            NSColor.systemRed.setFill(); NSBezierPath(ovalIn: dot).fill()
            return true
        }
    }
}
