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
