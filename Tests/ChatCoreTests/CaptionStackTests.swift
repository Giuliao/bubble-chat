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
        // The gutter can contain a soft shadow but never a solid plate.
        let rep = try #require(stack.bitmapImageRepForCachingDisplay(in: stack.bounds)); stack.cacheDisplay(in: stack.bounds, to: rep)
        func alphaAt(_ y: CGFloat) -> CGFloat {
            pixel(rep, in: stack, at: CGPoint(x: r[0].minX + 6, y: y))?.alphaComponent ?? -1
        }
        #expect(alphaAt(r[0].midY) > 0.5); #expect(alphaAt(r[1].midY) > 0.5)
        for y in Int(r[0].maxY + 1)..<Int(r[1].minY - 1) { #expect(alphaAt(CGFloat(y)) < 0.4) }
    }
    @MainActor @Test func shadowSeparatesEachPlateWithoutTintingItsInteriorAndFadesWithIt() throws {
        let stack = CaptionStack(frame: .zero)
        let screen = CGRect(x: -500, y: 0, width: 800, height: 600)
        var feed = BubbleFeed(), options = BubbleOptions()
        options.theme = .light; options.anchor = .bottomRight; options.bubbleBackgroundOpacity = 0.55
        options = options.forDisplay(systemDark: false)
        feed.update(UUID(), text: "测试阴影 Test shadow", final: true, now: 0)
        func sample(at time: Double, with options: BubbleOptions) throws -> (CGRect, CGRect, NSBitmapImageRep) {
            feed.advance(now: time, seconds: 1, animate: false, fadeDuration: 1)
            let frame = stack.update(items: feed.visible, screen: screen, options: options)
            stack.setFrameSize(frame.size)
            let plate = try #require(stack.backdrops.first?.frame)
            let rep = try #require(stack.bitmapImageRepForCachingDisplay(in: stack.bounds))
            stack.cacheDisplay(in: stack.bounds, to: rep)
            return (frame, plate, rep)
        }
        let (frame, plate, image) = try sample(at: 0, with: options)
        #expect(screen.contains(frame))
        #expect(frame.minX + plate.maxX == screen.maxX - 20)
        #expect(frame.maxY - plate.maxY == screen.minY + 20)
        let below = CGPoint(x: plate.midX, y: plate.maxY + 3)
        let above = CGPoint(x: plate.midX, y: plate.minY - 3)
        let bottomAlpha = try #require(pixel(image, in: stack, at: below)).alphaComponent
        let topAlpha = try #require(pixel(image, in: stack, at: above)).alphaComponent
        #expect(bottomAlpha > 0.07 && bottomAlpha < 0.3)
        #expect(bottomAlpha > topAlpha)
        let inside = try #require(pixel(image, in: stack, at: CGPoint(x: plate.midX, y: plate.maxY - 3)))
        #expect(abs(inside.alphaComponent - 0.55) < 0.02)
        let (_, _, fading) = try sample(at: 1.5, with: options)
        let fadingAlpha = try #require(pixel(fading, in: stack, at: below)).alphaComponent
        #expect(abs(fadingAlpha - bottomAlpha / 2) < 0.02)

        options.bezelColor.alpha = 0
        let (transparent, transparentPlate, _) = try sample(at: 1.5, with: options)
        #expect(transparent.size == transparentPlate.size)
        options.bubbleFrostedGlass = true
        let (_, glassPlate, glass) = try sample(at: 1.5, with: options)
        #expect((pixel(glass, in: stack, at: CGPoint(x: glassPlate.midX, y: glassPlate.maxY + 3))?.alphaComponent ?? 0) > 0.03)
        #expect((pixel(glass, in: stack, at: CGPoint(x: glassPlate.midX, y: glassPlate.maxY - 3))?.alphaComponent ?? -1) == 0)
    }

    @MainActor @Test func revealingPartOfAWrappedWordDoesNotMoveEarlierGlyphs() throws {
        var feed = BubbleFeed(), options = BubbleOptions(); options.maxTextWidth = 165
        let view = CaptionStack(frame: .zero), screen = CGRect(x: 0, y: 0, width: 900, height: 700)
        feed.update(UUID(), text: "看看窗台边 Evergreen。", final: true, now: 0, markdown: true)
        func snapshot() throws -> (CGRect, NSBitmapImageRep) {
            let box = view.update(items: feed.visible, screen: screen, options: options)
            view.setFrameSize(box.size)
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            return (try #require(view.rowFrames.first), rep)
        }
        feed.advance(now: 0, seconds: 10, rate: 24)
        feed.advance(now: 0.25, seconds: 10, rate: 24)
        #expect(feed.visible.first?.text == "看看窗台边 E")
        let (partial, early) = try snapshot()
        feed.advance(now: 0.5, seconds: 10, animate: false)
        let (full, late) = try snapshot()
        #expect(partial == full)
        func ink(_ image: NSBitmapImageRep) -> Set<Int> {
            var points = Set<Int>()
            for y in 0..<image.pixelsHigh { for x in 0..<image.pixelsWide {
                if let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.redComponent > 0.8, c.alphaComponent > 0.8 {
                    points.insert(y * image.pixelsWide + x)
                }
            } }
            return points
        }
        let prefix = ink(early), completed = ink(late)
        #expect(!prefix.isEmpty && prefix.isStrictSubset(of: completed))
    }

    @MainActor @Test func glassStrengthUpdatesOnlyTheMaterialMask() throws {
        let glass = FrostedBackdrop()
        glass.alphaValue = 0.6 // An already fading bubble.
        for strength in [1.0, 0.25, 0.0, 0.8] {
            glass.configure(cornerRadius: 8, strength: strength)
            let image = try #require(glass.maskImage)
            let data = try #require(image.tiffRepresentation)
            let mask = try #require(NSBitmapImageRep(data: data))
            let center = try #require(mask.colorAt(x: mask.pixelsWide / 2, y: mask.pixelsHigh / 2))
            let corner = try #require(mask.colorAt(x: 0, y: 0))
            #expect(abs(center.alphaComponent - strength) < 0.01)
            #expect(corner.alphaComponent == 0)
            #expect(glass.alphaValue == 0.6)
        }
    }

    @MainActor private func pixel(_ rep: NSBitmapImageRep, in view: NSView, at point: CGPoint) -> NSColor? {
        // NSBitmapImageRep starts at the top, like CaptionStack's local coordinates.
        let x = Int(point.x * CGFloat(rep.pixelsWide) / view.bounds.width)
        let y = Int(point.y * CGFloat(rep.pixelsHigh) / view.bounds.height)
        guard (0..<rep.pixelsWide).contains(x), (0..<rep.pixelsHigh).contains(y) else { return nil }
        return rep.colorAt(x: x, y: y)
    }

    @Test func arrivalRipplesSpreadTwiceAndSettleWithoutLooping() {
        typealias Motion = CaptionStack.BubbleArrival
        #expect(Motion.sample(age: nil, flow: .upward).rings.isEmpty)
        #expect(Motion.sample(age: 0, flow: .upward).offset > 0)
        #expect(Motion.sample(age: 0, flow: .downward).offset < 0)
        let early = Motion.sample(age: 0.12, flow: .downward)
        let later = Motion.sample(age: 0.26, flow: .downward)
        #expect(early.rings.count == 1 && later.rings.count == 2)
        #expect((later.rings.first?.outset ?? 0) > (early.rings.first?.outset ?? 0))
        for age in [0.87, 2, 10] {
            let settled = Motion.sample(age: age, flow: .downward)
            #expect(settled.offset == 0 && settled.rings.isEmpty)
        }
    }

    @MainActor @Test func arrivalDrawsOutsidePlateWithoutMovingItsFinalAnchor() throws {
        var feed = BubbleFeed()
        let screen = CGRect(x: 0, y: 0, width: 1024, height: 640)
        let view = CaptionStack(frame: .zero), options = BubbleOptions()
        feed.update(UUID(), text: "第一段\n\n第二段", final: true, now: 1)
        feed.advance(now: 10, seconds: 6, animate: false, paragraphDelay: 2)
        feed.advance(now: 11, seconds: 6, animate: false, paragraphDelay: 2)
        #expect(feed.visible.map(\.appearedAt) == [10])
        feed.advance(now: 12, seconds: 6, animate: false, paragraphDelay: 2)
        #expect(feed.visible.map(\.appearedAt) == [10, 12])
        let accent = BubbleColor(0, 0.5, 1)
        let early = view.update(items: feed.visible, screen: screen, options: options, rippleTime: 12.26, rippleAccent: accent)
        view.setFrameSize(early.size)
        let moving = view.backdrops[1].frame
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        let sy = CGFloat(image.pixelsHigh) / view.bounds.height
        let sx = CGFloat(image.pixelsWide) / view.bounds.width
        let scan = 0..<Int((moving.minX - 0.75) * sx)
        #expect(scan.contains { x in
            guard let ink = image.colorAt(x: x, y: Int(moving.midY * sy))?.usingColorSpace(.sRGB) else { return false }
            // Check blue ripple ink, not the black shadow in the same margin.
            return ink.alphaComponent > 0.1 && ink.blueComponent > ink.redComponent + 0.25
        })
        let settled = view.update(items: feed.visible, screen: screen, options: options, rippleTime: 13)
        #expect(settled == early)
        let settledImage = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: settledImage)
        let regular = view.update(items: feed.visible, screen: screen, options: options)
        #expect(settled == regular)
        let regularImage = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: regularImage)
        #expect(settledImage.tiffRepresentation == regularImage.tiffRepresentation)
    }

    @MainActor @Test func firstEntryDrawsAThinLineThenGrowsTheGlassWithoutRipples() throws {
        var feed = BubbleFeed()
        let view = CaptionStack(frame: .zero)
        var options = BubbleOptions()
        options.followCorner = .bottomRight
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 650)
        let target = CGRect(x: 420, y: 400, width: 160, height: 34)
        feed.update(UUID(), text: "首颗气泡\n\n下一段", final: true, now: 0)
        func render(_ time: Double) -> CGRect {
            feed.advance(now: time, seconds: 6, lineReveal: true)
            let box = view.update(items: feed.visible, screen: screen, options: options,
                                  rippleTime: time, rippleAccent: BubbleColor(0, 0.5, 1), target: target, revealTime: time)
            view.setFrameSize(box.size)
            return box
        }
        _ = render(0)
        let box = render(0.16)
        let row = try #require(view.rowFrames.first)
        #expect(view.backdrops.isEmpty)
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        #expect((pixel(image, in: view, at: CGPoint(x: row.minX + 8, y: row.midY))?.alphaComponent ?? 0) > 0.7)
        #expect((pixel(image, in: view, at: CGPoint(x: row.maxX - 8, y: row.midY))?.alphaComponent ?? 1) == 0)
        #expect((pixel(image, in: view, at: CGPoint(x: row.minX + 8, y: row.midY - 5))?.alphaComponent ?? 1) == 0)
        #expect(box.maxY - row.minY == target.minY - BubbleLayout.gap)
        #expect(box.minX + row.maxX == target.maxX)
        _ = render(0.44)
        let growing = try #require(view.backdrops.first)
        #expect(growing.frame.height > 2 && growing.frame.height < row.height)
        #expect(growing.opacity > 0 && growing.opacity < 1)
        _ = render(0.6)
        #expect(view.backdrops.first?.opacity == 1)
        #expect(feed.visible.first?.text == "首")
        _ = render(0.85)
        #expect(feed.visible.map(\.revealsWithLine) == [true, false])
    }

    @MainActor @Test func verticalLiftDoesNotMoveAnOutsideBubbleIntoItsTarget() throws {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 500)
        let view = CaptionStack(frame: .zero), options = BubbleOptions()
        var feed = BubbleFeed()
        feed.update(UUID(), text: "不要挡住焦点", final: true, now: 0)
        feed.advance(now: 0, seconds: 6, animate: false)
        _ = view.update(items: feed.visible, screen: screen, options: options)
        let height = try #require(view.rowFrames.first?.height)
        // Above cannot fit; below has room for the plate but not the usual gap.
        let target = CGRect(x: 21, y: 20 + height, width: 758, height: 450 - height)
        let box = view.update(items: feed.visible, screen: screen, options: options, rippleTime: 0, target: target)
        let row = try #require(view.rowFrames.first)
        #expect(box.maxY - row.minY <= target.minY)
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
