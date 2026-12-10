import AppKit
import Testing
@testable import BubbleDesktop
import ChatCore

struct CaptionStackTests {
    @MainActor @Test func multilineParagraphsActuallyRenderInSeparateRows() throws {
        let stack = CaptionStack(frame: .zero), o = BubbleOptions(), id = UUID()
        let screen = CGRect(x: -800, y: 0, width: 800, height: 600)
        #expect(o.anchor == .topLeft && o.flow == .downward)
        var f = BubbleFeed(); let first = String(repeating: "第一段很长，要自然换行。", count: 10)
        f.update(id, text: "**" + first + "**\n\n```bash\nsecond line\n```", final: true, now: 0, markdown: true)
        f.advance(now: 0, seconds: 1, animate: false, fadeDuration: 1)
        let one = stack.update(items: f.visible, screen: screen, options: o)
        f.advance(now: 0.25, seconds: 1, animate: false, fadeDuration: 1)
        let two = stack.update(items: f.visible, screen: screen, options: o)
        stack.setFrameSize(two.size)
        #expect(one.maxY == two.maxY && two.height > one.height)
        let r = stack.rowFrames; try #require(r.count == 2)
        #expect(stack.backdrops.map(\.frame) == r)
        #expect(stack.backdrops.allSatisfy { $0.radius > 0 && $0.opacity == 1 })
        try #require(r[0].maxY + 12 <= r[1].minY); #expect(r[0].height > 50)
        // Exercise AppKit's actual glyph drawing, not just model rectangles. Use a known
        // scaled backing store and inspect every scanline of the transparent gutter.
        let rep = try #require(stack.bitmapImageRepForCachingDisplay(in: stack.bounds)); stack.cacheDisplay(in: stack.bounds, to: rep)
        let scaleY = CGFloat(rep.pixelsHigh) / stack.bounds.height
        func alphaAt(_ y: CGFloat) -> CGFloat {
            // NSBitmapImageRep pixel rows start at the top of the cached image.
            let py = min(rep.pixelsHigh-1, max(0, Int(y * scaleY)))
            let px = Int(20 * CGFloat(rep.pixelsWide) / stack.bounds.width)
            return rep.colorAt(x: px, y: py)?.alphaComponent ?? -1
        }
        #expect(alphaAt(r[0].midY) > 0.5); #expect(alphaAt(r[1].midY) > 0.5)
        for y in Int(r[0].maxY + 1)..<Int(r[1].minY - 1) { #expect(alphaAt(CGFloat(y)) < 0.02) }
    }
    @MainActor @Test func fadingRowsKeepSlotsUntilFullyTransparent() throws {
        let screen = CGRect(x: 0, y: 0, width: 1024, height: 640), stack = CaptionStack(frame: .zero), o = BubbleOptions()
        var f = BubbleFeed(); f.update(UUID(), text: "一\n\n二\n\n三\n\n四", final: true, now: 0)
        func step(_ t: Double) -> [CGRect] {
            f.advance(now: t, seconds: 1, animate: false, fadeDuration: 2)
            _ = stack.update(items: f.visible, screen: screen, options: o); return stack.rowFrames
        }
        _ = step(0); _ = step(0.25); let original = step(0.5)
        for t in [1.0, 1.25, 1.75, 2.9] { #expect(step(t) == original); #expect(f.visible.count == 3); #expect(f.visible.last?.text == "三") }
        #expect(f.visible[0].opacity > 0 && f.visible[0].opacity < 0.1)
        let after = step(3); #expect(f.visible.map(\.text) == ["二", "三", "四"]); #expect(after.count == 3)
        for i in 1..<after.count { #expect(after[i-1].maxY + 12 <= after[i].minY) }
    }
}
