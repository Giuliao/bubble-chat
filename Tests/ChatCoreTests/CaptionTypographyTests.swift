import AppKit
import Testing
@testable import BubbleDesktop
import ChatCore

struct CaptionTypographyTests {
    @Test func typographyPreferencesPersistAndMigrate() throws {
        let old = try JSONDecoder().decode(BubbleOptions.self, from: Data(#"{"fontSize":22,"seconds":7}"#.utf8))
        #expect(old.fontSize == 22 && old.seconds == 7)
        #expect(old.letterSpacing == 0 && old.lineSpacing == 0 && old.maxTextWidth == nil)
        var custom = old
        custom.letterSpacing = 2.5; custom.lineSpacing = 8; custom.maxTextWidth = 320
        let copy = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(custom))
        #expect(copy.normalized == custom)
        custom.letterSpacing = 30; custom.lineSpacing = -1; custom.maxTextWidth = 2000
        #expect(custom.normalized.letterSpacing == 8 && custom.normalized.lineSpacing == 0 && custom.normalized.maxTextWidth == 960)
    }

    @MainActor @Test func reflowsAlreadyVisibleTextWhenSettingsChange() {
        let stack = CaptionStack(frame: .zero)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var f = BubbleFeed(); var o = BubbleOptions()
        f.update(UUID(), text: "一二三四五六七八九十\n第二行文字", final: true, now: 0)
        f.advance(now: 0, seconds: 6, animate: false)
        let original = stack.update(items: f.visible, screen: screen, options: o)
        o.letterSpacing = 5
        let wider = stack.update(items: f.visible, screen: screen, options: o)
        #expect(wider.width > original.width)
        o.lineSpacing = 12
        let taller = stack.update(items: f.visible, screen: screen, options: o)
        #expect(taller.height > wider.height)
        o.maxTextWidth = 160
        let wrapped = stack.update(items: f.visible, screen: screen, options: o)
        #expect(stack.rowFrames.first?.width == 186 && wrapped.height > taller.height)
        #expect(wrapped.maxY == original.maxY)

        let small = CGRect(x: 0, y: 0, width: 220, height: 700)
        o.maxTextWidth = 960
        let clamped = stack.update(items: f.visible, screen: small, options: o)
        let plate = stack.rowFrames.first
        #expect((plate?.width ?? .infinity) <= small.width - 40)
        #expect(small.contains(clamped))
    }

    @MainActor @Test func balancesOnlySparseTailsWithoutAddingALine() {
        let font = NSFont.systemFont(ofSize: 20)
        func text(_ count: Int) -> NSAttributedString {
            NSAttributedString(string: String(repeating: "山", count: count), attributes: [.font: font])
        }
        let cap = ceil(text(10).size().width) + 1
        for count in [21, 29, 5] {
            let value = text(count)
            let original = CaptionTextLayout(value, limit: cap, balanceProse: false)
            let balanced = CaptionTextLayout(value, limit: cap, balanceProse: true)
            #expect(balanced.height(revealing: count) == original.height(revealing: count))
            if count == 21 {
                #expect(balanced.width < original.width)
                #expect(balanced.height(revealing: count - 3) == balanced.height(revealing: count))
                #expect(original.height(revealing: count - 3) < original.height(revealing: count))
            } else { #expect(balanced.width == original.width) }
        }
    }

    @MainActor @Test func typingUsesFinalWrapAndKeepsTheEdgeNearestTheTarget() throws {
        let stack = CaptionStack(frame: .zero), screen = CGRect(x: 0, y: 0, width: 1100, height: 600)
        var options = BubbleOptions(); options.maxTextWidth = 240
        let message = "先看看。\n\n翻到下一页的时候，试着把手边的灯向窗户挪一点，看书会舒服一些。"
        for left in [true, false] {
            let target = CGRect(x: left ? 720 : 60, y: 0, width: 300, height: screen.height)
            var feed = BubbleFeed(); feed.update(UUID(), text: message, final: true, now: 0, markdown: true)
            feed.advance(now: 0, seconds: 10, animate: false)
            feed.advance(now: 0.1, seconds: 10)
            let opening = stack.update(items: feed.visible, screen: screen, options: options, target: target)
            let partial = try #require(stack.rowFrames.last)
            #expect(feed.visible.count == 2 && feed.visible.last?.text == "翻")
            feed.advance(now: 1, seconds: 10, animate: false)
            let final = stack.update(items: feed.visible, screen: screen, options: options, target: target)
            let full = try #require(stack.rowFrames.last)
            #expect(full.width == partial.width && full.height > partial.height)
            #expect(stack.rowFrames[0].width < full.width)
            let edge = left ? target.minX - BubbleLayout.gap : target.maxX + BubbleLayout.gap
            #expect(opening.minX + (left ? partial.maxX : partial.minX) == edge)
            for row in stack.rowFrames { #expect(final.minX + (left ? row.maxX : row.minX) == edge) }
        }
    }

    @MainActor @Test func widthIsAMaximumNotAFixedFrame() {
        let stack = CaptionStack(frame: .zero)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var f = BubbleFeed(); var o = BubbleOptions()
        f.update(UUID(), text: "短句", final: true, now: 0)
        f.advance(now: 0, seconds: 6, animate: false)
        let auto = stack.update(items: f.visible, screen: screen, options: o)
        o.maxTextWidth = 960
        let custom = stack.update(items: f.visible, screen: screen, options: o)
        #expect(custom.size == auto.size)
    }
}
