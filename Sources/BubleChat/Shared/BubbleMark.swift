import AppKit

/// Two rising soap bubbles. The monochrome small-size variant follows the silhouette rather than shrinking the artwork.
@MainActor enum BubbleMark {
    static let template: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let main = NSBezierPath(ovalIn: NSRect(x: 1.4, y: 1.65, width: 11.2, height: 11.2))
            main.lineWidth = 1.55; main.stroke()
            let small = NSBezierPath(ovalIn: NSRect(x: 12.1, y: 12.25, width: 4.65, height: 4.65))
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

    // Keep the real status button and its template glyph; the dot never intercepts mouse events.
    final class Dot: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)).fill()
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
