import AppKit
import ChatCore

/// One clipped drawing surface in one nonactivating panel. No per-bubble window animations.
@MainActor public final class CaptionStack: NSView {
    public override var isFlipped: Bool { true }
    private struct Row { let key: BubbleFeed.Key; let text: NSAttributedString; let frame: CGRect; let alpha: Double }
    private struct Typography: Equatable {
        let font, letterSpacing, lineSpacing, width: CGFloat
        let color: BubbleColor
    }
    private struct Measurement {
        let text: String
        let content: BubbleText
        let typography: Typography
        let rendered: NSAttributedString
        let attributed: NSAttributedString
        let size: CGSize
    }
    private var cache = [BubbleFeed.Key: Measurement]()
    private var rows: [Row] = []
    var rowFrames: [CGRect] { rows.map(\.frame) }
    public var backdrops: [(frame: CGRect, radius: CGFloat, opacity: Double)] {
        rows.map { ($0.frame, cornerRadius(for: $0), $0.alpha) }
    }
    private func cornerRadius(for row: Row) -> CGFloat {
        min(row.frame.height / 2, (cache[row.key]?.typography.font ?? 24) * 0.62)
    }
    private var fill: NSColor = .black
    private func color(_ c: BubbleColor) -> NSColor { NSColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha) }
    private let flags: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
    private let dx: CGFloat = 13, dy: CGFloat = 7

    static func render(_ content: BubbleText, fontSize: CGFloat, textColor: NSColor,
                       letterSpacing: CGFloat, lineSpacing: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        var base: [NSAttributedString.Key: Any] = [.foregroundColor: textColor, .paragraphStyle: paragraph]
        if letterSpacing != 0 { base[.kern] = letterSpacing }
        let normal = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        if content.runs.isEmpty {
            base[.font] = normal
            return NSAttributedString(string: content.string, attributes: base)
        }
        let result = NSMutableAttributedString()
        for run in content.runs {
            let style = run.style
            let scale: CGFloat = style.headingLevel.map { $0 == 1 ? 1.25 : ($0 == 2 ? 1.15 : 1.06) } ?? 1
            let size = fontSize * scale
            let weight: NSFont.Weight = (style.bold || style.headingLevel != nil) ? .bold : .medium
            var font = style.code ? NSFont.monospacedSystemFont(ofSize: size * 0.93, weight: weight)
                                  : (scale == 1 && weight == .medium ? normal : NSFont.systemFont(ofSize: size, weight: weight))
            if style.italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attributes = base
            attributes[.font] = font
            if style.link { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if style.strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            result.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        return result
    }

    /// Returns the one window's desktop frame. Rows use top-down local coordinates.
    public func update(items: [BubbleFeed.Item], screen: CGRect, options o: BubbleOptions) -> CGRect {
        let autoWidth = min(max(380, screen.width * 0.42), 630) - 2 * dx
        let available = max(1, min(screen.width - 40 - 2 * dx, o.maxTextWidth ?? autoWidth))
        let typography = Typography(font: o.fontSize, letterSpacing: o.letterSpacing, lineSpacing: o.lineSpacing, width: available, color: o.textColor)
        let maxHeight = max(1, floor((screen.height - 40 - 2 * BubbleLayout.gap) / 3))
        var nextCache = [BubbleFeed.Key: Measurement]()
        let measures = items.map { item -> Measurement in
            let m: Measurement
            let previous = cache[item.key]
            if let c = previous, c.text == item.text, c.content == item.content, c.typography == typography { m = c }
            else {
                let rendered: NSAttributedString
                if let c = previous, c.content == item.content, c.typography == typography { rendered = c.rendered }
                else {
                    rendered = Self.render(item.content, fontSize: typography.font, textColor: color(typography.color),
                                           letterSpacing: typography.letterSpacing, lineSpacing: typography.lineSpacing)
                }
                // The feed reveals whole graphemes; AppKit indexes the styled string in UTF-16.
                let attributed = rendered.attributedSubstring(from: NSRange(location: 0, length: item.text.utf16.count))
                let natural = max(1, ceil(attributed.size().width))
                let w = min(natural, available)
                let measured = attributed.boundingRect(with: CGSize(width: w, height: CGFloat.greatestFiniteMagnitude), options: flags)
                m = Measurement(text: item.text, content: item.content, typography: typography, rendered: rendered,
                                attributed: attributed, size: CGSize(width: w + 2 * dx, height: ceil(measured.height) + 2 * dy))
            }
            nextCache[item.key] = m; return m
        }
        cache = nextCache
        let sizes = measures.map { CGSize(width: $0.size.width, height: min(maxHeight, $0.size.height)) }
        let world = BubbleLayout.frames(sizes: sizes, screen: screen, anchor: o.anchor, flow: o.flow)
        let box = world.reduce(CGRect.null) { $0.union($1) }
        guard !box.isNull else { rows = []; needsDisplay = true; return .zero }
        rows = items.indices.map { i in
            let r = world[i]; let local = CGRect(x: r.minX - box.minX, y: box.maxY - r.maxY, width: r.width, height: r.height)
            return Row(key: items[i].key, text: measures[i].attributed, frame: local, alpha: items[i].opacity)
        }
        fill = color(o.bezelColor); needsDisplay = true; return box
    }
    public override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill(); dirtyRect.fill(using: .copy)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for row in rows where row.frame.intersects(dirtyRect) {
            ctx.saveGState(); defer { ctx.restoreGState() }
            ctx.setAlpha(row.alpha); ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            let radius = cornerRadius(for: row)
            let plate = NSBezierPath(roundedRect: row.frame, xRadius: radius, yRadius: radius)
            plate.addClip(); fill.setFill(); plate.fill()
            let area = row.frame.insetBy(dx: dx, dy: dy)
            if area.width > 0 && area.height > 0 {
                ctx.clip(to: area); let h = max(area.height, (cache[row.key]?.size.height ?? row.frame.height) - 2 * dy)
                row.text.draw(with: CGRect(x: area.minX, y: area.maxY-h, width: area.width, height: h), options: flags)
            }
            ctx.endTransparencyLayer()
        }
    }
}
