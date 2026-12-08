import Foundation
import Testing
@testable import ChatCore

struct BubbleAdjustmentTests {
    @Test func oldPreferencesPreserveAppearanceAndPlayback() throws {
        let v = try JSONDecoder().decode(BubbleOptions.self, from: Data(#"{"flow":"downward","fontSize":29,"seconds":12,"charactersPerSecond":40}"#.utf8))
        #expect(v.fontSize == 29 && v.seconds == 12 && v.charactersPerSecond == 40 && v.flow == .downward)
        #expect(v.paragraphDelay == 0 && v.fadeDuration == 0.22)
        #expect(v.bezelColor == BubbleColor(0, 0, 0, 0.84) && v.textColor == BubbleColor(1, 1, 1))
    }
    @Test func customRGBAAndTimingsPersistAndClamp() throws {
        var v = BubbleOptions(); v.paragraphDelay = 3.4; v.fadeDuration = 1.22
        v.bezelColor = BubbleColor(0.2, 0.6, 0.8, 0.42); v.textColor = BubbleColor(1, 0.4, 0.7, 0.75)
        let decoded = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(v)); #expect(decoded.normalized == v)
        #expect(v.effectiveFadeDuration(reduceMotion: false) == 1.22 && v.effectiveFadeDuration(reduceMotion: true) == 0)
        v.fadeDuration = -0.2; v.paragraphDelay = 60; v.textColor = BubbleColor(4, -1, 0.1, 5)
        #expect(v.normalized.fadeDuration == 0 && v.normalized.paragraphDelay == 5)
        #expect(v.normalized.textColor == BubbleColor(1, 0, 0.1, 1))
    }
    @Test func delayStartsAfterTypingAndSurvivesLingerExpiry() {
        var f = BubbleFeed(); f.update(UUID(), text: "甲乙丙\n\n丁", final: true, now: 0)
        func tick(_ time: Double) { f.advance(now: time, seconds: 1, rate: 8, paragraphDelay: 3) }
        tick(0); #expect(f.visible.map(\.text) == ["甲"])
        tick(0.125); tick(0.25); #expect(f.visible.map(\.text) == ["甲乙丙"])
        tick(1.25); #expect(f.visible.isEmpty && f.hasWork)
        tick(3.24); #expect(f.visible.isEmpty)
        tick(3.25); #expect(f.visible.map(\.text) == ["丁"])
    }
    @Test func changingDelayDoesNotDelaySeparateMessagesOrStatuses() {
        var f = BubbleFeed(); let id = UUID()
        f.update(id, text: "甲\n\n乙", final: true, now: 0); f.advance(now: 0, seconds: 1, paragraphDelay: 5)
        f.update(UUID(), text: "状态", final: true, now: 0.1, instant: true); f.advance(now: 0.1, seconds: 1, paragraphDelay: 5)
        #expect(f.visible.map(\.text) == ["甲", "状态"])
        f.advance(now: 0.2, seconds: 1, paragraphDelay: 0); #expect(f.visible.map(\.text) == ["甲", "状态", "乙"])
        f.update(UUID(), text: "新", final: true, now: 1.3); f.advance(now: 1.3, seconds: 1, paragraphDelay: 5)
        #expect(f.visible.map(\.text) == ["新"])
    }
}
