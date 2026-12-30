import AppKit

/// Keep line breaks and glyph positions from the complete Markdown block while its prefix is revealed.
@MainActor final class CaptionTextLayout {
    private let storage: NSTextStorage
    private let manager = NSLayoutManager()
    private let container: NSTextContainer
    private(set) var width: CGFloat

    init(_ text: NSAttributedString, limit: CGFloat, balanceProse: Bool) {
        width = min(limit, max(1, ceil(text.size().width)))
        storage = NSTextStorage(attributedString: text)
        container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        // A hard break, code block, or list has an authored shape. Never balance its last line.
        guard balanceProse, width == limit, text.length <= 4096 else { return }
        let original = lineWidths()
        guard original.count > 1, let tail = original.last, tail < width * 0.38 else { return }
        let cap = width, height = manager.usedRect(for: container).height
        let mean = original.reduce(0, +) / CGFloat(original.count)
        // Approach the mean conservatively; CJK punctuation and indivisible words can invalidate the estimate.
        for fraction in [0.8, 0.55, 0.3] {
            let candidate = ceil(max(cap * 0.72, cap - (cap - mean) * fraction))
            guard candidate < cap else { continue }
            resize(to: candidate)
            let lines = lineWidths()
            if lines.count == original.count, (lines.last ?? 0) > tail + cap * 0.08,
               manager.usedRect(for: container).height <= height { return }
        }
        resize(to: cap)
    }

    private func resize(to value: CGFloat) {
        width = value
        container.size = CGSize(width: value, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
    }

    private func lineWidths() -> [CGFloat] {
        var result: [CGFloat] = []
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, used, _, _, _ in
            result.append(used.width)
        }
        return result
    }

    private func visibleGlyphs(_ utf16Count: Int) -> NSRange {
        var actual = NSRange()
        var glyphs = manager.glyphRange(forCharacterRange: NSRange(location: 0, length: utf16Count), actualCharacterRange: &actual)
        // A ligature can span the reveal boundary. Don't paint the rest of the word early.
        if NSMaxRange(actual) > utf16Count, glyphs.length > 0 {
            let nextGlyph = manager.glyphRange(forCharacterRange: NSRange(location: utf16Count, length: 1), actualCharacterRange: nil)
            glyphs.length = min(glyphs.length, nextGlyph.location)
        }
        return glyphs
    }

    func height(revealing count: Int) -> CGFloat {
        let glyphs = visibleGlyphs(count)
        guard manager.numberOfGlyphs > 0 else { return 0 }
        // Even an empty first frame of the line reveal needs the height of its opening line.
        let last = max(0, NSMaxRange(glyphs) - 1)
        return ceil(manager.lineFragmentUsedRect(forGlyphAt: last, effectiveRange: nil).maxY)
    }

    func draw(revealing count: Int, at origin: CGPoint) {
        let glyphs = visibleGlyphs(count)
        if glyphs.length > 0 { manager.drawGlyphs(forGlyphRange: glyphs, at: origin) }
    }
}
