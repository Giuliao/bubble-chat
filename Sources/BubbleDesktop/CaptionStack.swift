import AppKit
import ChatCore

/// One clipped drawing surface in one nonactivating panel. No per-bubble window animations.
@MainActor public final class CaptionStack: NSView {
    public override var isFlipped: Bool { true }
    private struct Row {
        let key: BubbleFeed.Key
        let text: NSAttributedString
        let frame: CGRect
        let alpha: Double
        let arrival: BubbleArrival
        let reveal: LineReveal?
        var plateFrame: CGRect { reveal?.frame ?? frame }
    }
    struct LineReveal {
        let frame: CGRect
        let expansion: CGFloat

        static func sample(frame: CGRect, age: TimeInterval?) -> Self? {
            guard let age, age >= 0, age < BubbleFeed.lineRevealDuration else { return nil }
            let drawDuration = 0.32
            let draw = min(1, age / drawDuration)
            let expansion = min(1, max(0, (age - drawDuration) / (BubbleFeed.lineRevealDuration - drawDuration)))
            func ease(_ value: CGFloat) -> CGFloat { value * value * (3 - 2 * value) }
            let e = ease(expansion)
            let height = 2 + (frame.height - 2) * e
            let width = max(2, frame.width * ease(draw))
            return Self(frame: CGRect(x: frame.minX, y: frame.midY - height / 2, width: width, height: height), expansion: e)
        }
    }
    struct BubbleArrival {
        struct Ring {
            let outset, alpha: CGFloat
        }
        var offset: CGFloat = 0
        var rings: [Ring] = []
        // The existing 12pt gutter stays clear of the neighbouring plate.
        static let padding: CGFloat = 12
        static func sample(age: TimeInterval?, flow: BubbleFlow) -> Self {
            guard let age, age >= 0, age < 0.86 else { return Self() }
            let t = min(1, age / 0.42)
            // Quick lift with a small, damped overshoot, then stay still.
            let offset = cos(t * 4.2) * pow(1 - t, 2) * (flow == .upward ? 6 : -6)
            let rings: [Ring] = [0.0, 0.17].enumerated().compactMap { index, delay in
                let progress = (age - delay) / 0.69
                guard (0..<1).contains(progress) else { return nil }
                let spread = 1 - pow(1 - progress, 1.8)
                let opacity = min(1, progress / 0.13) * pow(1 - progress, 1.35)
                return Ring(outset: 1.8 + 3.6 * spread, alpha: (index == 0 ? 0.74 : 0.48) * opacity)
            }
            return Self(offset: offset, rings: rings)
        }
    }
    private struct Typography: Equatable {
        let font, letterSpacing, lineSpacing, width: CGFloat
        let color: BubbleColor
    }
    struct TableLayout {
        struct Cell { let range: NSRange; let frame: CGRect }
        let rows: [[Cell]]
        let size: CGSize
    }
    private struct Measurement {
        let text: String
        let content: BubbleText
        let typography: Typography
        let rendered: NSAttributedString
        let attributed: NSAttributedString
        let table: TableLayout?
        let textLayout: CaptionTextLayout?
        let size: CGSize
    }
    private var cache = [BubbleFeed.Key: Measurement]()
    private var rows: [Row] = []
    var rowFrames: [CGRect] { rows.map(\.frame) }
    public var backdrops: [(frame: CGRect, radius: CGFloat, opacity: Double)] {
        rows.compactMap { row in
            let opacity = row.alpha * (row.reveal?.expansion ?? 1)
            return opacity > 0 ? (row.plateFrame, cornerRadius(for: row), Double(opacity)) : nil
        }
    }
    private func cornerRadius(for row: Row) -> CGFloat {
        min(row.plateFrame.height / 2, (cache[row.key]?.typography.font ?? 24) * 0.62)
    }
    private static let shadowPadding: CGFloat = 18
    private static let shadowBlur: CGFloat = 7
    private var shadowOpacity: CGFloat = 0
    private var fill: NSColor = .black
    private var rippleInk: NSColor = .controlAccentColor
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
        var headings: [Int] = [], markers: [NSRange] = []
        for run in content.runs {
            if run.style.headingLevel != nil || run.style.lead { headings.append(result.length) }
            if run.style.listMarker { markers.append(NSRange(location: result.length, length: run.text.utf16.count)) }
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
        let string = result.string as NSString
        for start in Set(headings.map { string.paragraphRange(for: NSRange(location: $0, length: 0)).location }) {
            let range = string.paragraphRange(for: NSRange(location: start, length: 0))
            guard NSMaxRange(range) < result.length else { continue }
            let style = NSMutableParagraphStyle(); style.lineSpacing = lineSpacing
            style.paragraphSpacing = fontSize * 0.22
            result.addAttribute(.paragraphStyle, value: style, range: range)
        }
        for marker in markers {
            let range = string.paragraphRange(for: marker)
            let prefix = NSRange(location: range.location, length: NSMaxRange(marker) - range.location)
            let style = NSMutableParagraphStyle(); style.lineSpacing = lineSpacing
            style.headIndent = result.attributedSubstring(from: prefix).size().width
            result.addAttribute(.paragraphStyle, value: style, range: range)
        }
        return result
    }

    static func layoutTable(_ table: BubbleText.Table, text: NSAttributedString, width: CGFloat) -> TableLayout {
        let widths = (0..<table.columns).map { index in
            table.rows.reduce(CGFloat(20)) { widest, row in
                let cell = row[index]
                let value = text.attributedSubstring(from: cell.range)
                return max(widest, ceil(value.size().width) + 12)
            }
        }
        let target = min(width, widths.reduce(0, +))
        let base = min(44, target / CGFloat(table.columns))
        let excess = widths.map { max(0, $0 - base) }
        let total = excess.reduce(0, +)
        let columns = excess.map { base + (total == 0 ? 0 : (target - base * CGFloat(table.columns)) * $0 / total) }
        var y: CGFloat = 0
        let rows = table.rows.map { row in
            var x: CGFloat = 0
            var height: CGFloat = 0
            for (index, cell) in row.enumerated() {
                let value = text.attributedSubstring(from: cell.range)
                let inset = min(6, columns[index] / 5)
                let bounds = value.boundingRect(with: CGSize(width: max(1, columns[index] - 2 * inset), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
                height = max(height, ceil(bounds.height) + 8)
            }
            let result = row.enumerated().map { index, cell in
                let frame = CGRect(x: x, y: y, width: columns[index], height: height)
                x += columns[index]
                return TableLayout.Cell(range: cell.range, frame: frame)
            }
            y += height
            return result
        }
        return TableLayout(rows: rows, size: CGSize(width: target, height: y))
    }

    /// Returns the one window's desktop frame. Rows use top-down local coordinates.
    public func update(items: [BubbleFeed.Item], screen: CGRect, options o: BubbleOptions,
                       rippleTime: TimeInterval? = nil, rippleAccent: BubbleColor? = nil,
                       target: CGRect? = nil, revealTime: TimeInterval? = nil) -> CGRect {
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
                let table = item.content.table.map {
                    if let previous, previous.content == item.content, previous.typography == typography, let layout = previous.table { return layout }
                    return Self.layoutTable($0, text: rendered, width: available)
                }
                let layout: CaptionTextLayout?
                if table == nil, !item.content.runs.isEmpty {
                    if let previous, previous.content == item.content, previous.typography == typography {
                        layout = previous.textLayout
                    } else {
                        let prose = !rendered.string.contains(where: \.isNewline)
                            && !item.content.runs.allSatisfy(\.style.code)
                            && !item.content.runs.contains { $0.style.listMarker || $0.style.headingLevel != nil }
                        layout = CaptionTextLayout(rendered, limit: available, balanceProse: prose)
                    }
                } else { layout = nil }
                let inner: CGSize
                if let table {
                    let lastVisible = table.rows.last { $0.first.map { $0.range.location < attributed.length } ?? false }
                    let openingHeight = item.revealsWithLine ? (table.rows.first?.first?.frame.height ?? 0) : 0
                    inner = CGSize(width: table.size.width, height: lastVisible?.first?.frame.maxY ?? openingHeight)
                } else if let layout {
                    inner = CGSize(width: layout.width, height: layout.height(revealing: attributed.length))
                } else {
                    let sample = attributed.length == 0 && item.revealsWithLine && rendered.length > 0
                        ? rendered.attributedSubstring(from: (rendered.string as NSString).rangeOfComposedCharacterSequence(at: 0)) : attributed
                    let minimum = item.revealsWithLine ? min(96, ceil(rendered.size().width)) : 1
                    let w = min(max(1, minimum, ceil(sample.size().width)), available)
                    let measured = sample.boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude), options: flags)
                    inner = CGSize(width: w, height: ceil(measured.height))
                }
                m = Measurement(text: item.text, content: item.content, typography: typography, rendered: rendered,
                                attributed: attributed, table: table, textLayout: layout, size: CGSize(width: inner.width + 2 * dx, height: inner.height + 2 * dy))
            }
            nextCache[item.key] = m; return m
        }
        cache = nextCache
        let sizes = measures.map { CGSize(width: $0.size.width, height: min(maxHeight, $0.size.height)) }
        let context = target.flatMap { BubbleLayout.contextFrames(sizes: sizes, screen: screen, target: $0,
                                                                   corner: o.followCorner, flow: o.flow) }
        let world = context ?? BubbleLayout.frames(sizes: sizes, screen: screen, anchor: o.anchor, flow: o.flow)
        let contentBox = world.reduce(CGRect.null) { $0.union($1) }
        guard !contentBox.isNull else { rows = []; needsDisplay = true; return .zero }
        // Reserve room outside the plates without moving their screen anchors or glass.
        // A fully transparent plate without glass should remain text-only.
        let bezel = o.bezelColor
        let luminance = 0.2126 * bezel.red + 0.7152 * bezel.green + 0.0722 * bezel.blue
        let strength = luminance > 0.5 ? 0.28 : 0.38
        shadowOpacity = strength * max(o.bubbleFrostedGlass ? o.bubbleBlurStrength : 0, min(1, bezel.alpha * 2))
        let padding = max(shadowOpacity > 0 ? Self.shadowPadding : 0,
                          rippleTime == nil ? 0 : BubbleArrival.padding)
        let box = contentBox.insetBy(dx: -padding, dy: -padding)
        rows = items.indices.map { i in
            let r = world[i]
            let item = items[i]
            var arrival = BubbleArrival.sample(age: item.revealsWithLine ? nil : rippleTime.map { $0 - item.appearedAt }, flow: o.flow)
            if let target, context != nil {
                // Limit vertical lift to the free gutter when a row is just outside the target.
                if r.minY >= target.maxY { arrival.offset = min(arrival.offset, r.minY - target.maxY) }
                if r.maxY <= target.minY { arrival.offset = max(arrival.offset, r.maxY - target.minY) }
            }
            let local = CGRect(x: r.minX - box.minX, y: box.maxY - r.maxY + arrival.offset, width: r.width, height: r.height)
            let reveal = LineReveal.sample(frame: local, age: item.revealsWithLine && item.text.isEmpty ? revealTime.map { $0 - item.appearedAt } : nil)
            return Row(key: item.key, text: measures[i].attributed, frame: local, alpha: item.opacity, arrival: arrival, reveal: reveal)
        }
        fill = color(o.bezelColor)
        rippleInk = rippleAccent.map(color) ?? .controlAccentColor
        needsDisplay = true
        return box
    }
    private func draw(table: TableLayout, prefix: NSAttributedString, origin: CGPoint, in area: CGRect, context: CGContext) {
        for (index, cells) in table.rows.enumerated() {
            guard let first = cells.first, first.range.location < prefix.length else { break }
            let row = CGRect(x: origin.x, y: origin.y + first.frame.minY, width: table.size.width, height: first.frame.height)
            guard row.intersects(area) else { continue }
            let ink = (prefix.attribute(.foregroundColor, at: first.range.location, effectiveRange: nil) as? NSColor) ?? .labelColor
            if index == 0 { ink.withAlphaComponent(ink.alphaComponent * 0.12).setFill(); row.fill() }
            context.setStrokeColor(ink.withAlphaComponent(ink.alphaComponent * 0.24).cgColor)
            context.setLineWidth(1)
            context.move(to: CGPoint(x: row.minX, y: row.maxY - 0.5))
            context.addLine(to: CGPoint(x: row.maxX, y: row.maxY - 0.5))
            for cell in cells.dropFirst() {
                let x = origin.x + cell.frame.minX
                context.move(to: CGPoint(x: x, y: row.minY))
                context.addLine(to: CGPoint(x: x, y: row.maxY))
            }
            context.strokePath()
            for cell in cells {
                let count = min(cell.range.length, prefix.length - cell.range.location)
                guard count > 0 else { continue }
                let value = prefix.attributedSubstring(from: NSRange(location: cell.range.location, length: count))
                let inset = min(6, cell.frame.width / 5)
                let frame = cell.frame.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: inset, dy: 4)
                context.saveGState(); context.clip(to: frame)
                value.draw(with: frame, options: flags)
                context.restoreGState()
            }
        }
    }

    private func drawShadows(in context: CGContext, dirtyRect: CGRect) {
        guard shadowOpacity > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        // Keep the silhouette out of translucent plates and glass, including adjacent rows.
        let outsidePlates = CGMutablePath()
        outsidePlates.addRect(bounds)
        for row in rows where (row.reveal?.expansion ?? 1) > 0 {
            let radius = cornerRadius(for: row)
            outsidePlates.addRoundedRect(in: row.plateFrame, cornerWidth: radius, cornerHeight: radius)
        }
        context.addPath(outsidePlates)
        context.clip(using: .evenOdd)
        for row in rows where row.alpha > 0 && (row.reveal?.expansion ?? 1) > 0 {
            let extent = row.plateFrame.insetBy(dx: -Self.shadowPadding, dy: -Self.shadowPadding)
            guard extent.intersects(dirtyRect) else { continue }
            let radius = cornerRadius(for: row)
            context.saveGState()
            context.setAlpha(row.alpha * (row.reveal?.expansion ?? 1))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.setShadow(offset: CGSize(width: 0, height: -3), blur: Self.shadowBlur,
                              color: CGColor(gray: 0, alpha: shadowOpacity))
            context.addPath(CGPath(roundedRect: row.plateFrame, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
            context.restoreGState()
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill(); dirtyRect.fill(using: .copy)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        drawShadows(in: ctx, dirtyRect: dirtyRect)
        // Draw the ripples below every plate, so they never wash over adjacent text.
        for row in rows where !row.arrival.rings.isEmpty && row.frame.insetBy(dx: -BubbleArrival.padding, dy: -BubbleArrival.padding).intersects(dirtyRect) {
            ctx.saveGState()
            let radius = cornerRadius(for: row)
            for ring in row.arrival.rings where ring.alpha > 0 {
                let rect = row.frame.insetBy(dx: -ring.outset, dy: -ring.outset)
                let outline = NSBezierPath(roundedRect: rect, xRadius: radius + ring.outset, yRadius: radius + ring.outset)
                outline.lineWidth = 1.5
                rippleInk.withAlphaComponent(rippleInk.alphaComponent * ring.alpha * row.alpha).setStroke()
                outline.stroke()
            }
            ctx.restoreGState()
        }
        for row in rows where row.frame.intersects(dirtyRect) {
            ctx.saveGState(); defer { ctx.restoreGState() }
            ctx.setAlpha(row.alpha); ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            let radius = cornerRadius(for: row)
            let plate = NSBezierPath(roundedRect: row.plateFrame, xRadius: radius, yRadius: radius)
            plate.addClip(); fill.setFill(); plate.fill()
            if let reveal = row.reveal {
                rippleInk.withAlphaComponent(rippleInk.alphaComponent * (1 - reveal.expansion)).setFill()
                plate.fill()
                ctx.endTransparencyLayer()
                continue
            }
            let area = row.frame.insetBy(dx: dx, dy: dy)
            if area.width > 0 && area.height > 0 {
                ctx.clip(to: area)
                let h = max(area.height, (cache[row.key]?.size.height ?? row.frame.height) - 2 * dy)
                let origin = CGPoint(x: area.minX, y: area.maxY - h)
                if let table = cache[row.key]?.table {
                    draw(table: table, prefix: row.text, origin: origin, in: area, context: ctx)
                } else if let layout = cache[row.key]?.textLayout {
                    layout.draw(revealing: row.text.length, at: origin)
                } else {
                    row.text.draw(with: CGRect(origin: origin, size: CGSize(width: area.width, height: h)), options: flags)
                }
            }
            ctx.endTransparencyLayer()
        }
    }
}
