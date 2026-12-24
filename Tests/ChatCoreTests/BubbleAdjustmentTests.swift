import Foundation
import Testing
@testable import ChatCore

struct BubbleAdjustmentTests {
    @Test func oldPreferencesPreserveAppearanceAndPlayback() throws {
        let v = try JSONDecoder().decode(BubbleOptions.self, from: Data(#"{"flow":"downward","fontSize":29,"seconds":12,"charactersPerSecond":40}"#.utf8))
        #expect(v.fontSize == 29 && v.seconds == 12 && v.charactersPerSecond == 40 && v.flow == .downward)
        #expect(v.paragraphDelay == 0 && v.fadeDuration == 0.22)
        #expect(v.showsArrivalRipple(reduceMotion: false) && !v.showsArrivalRipple(reduceMotion: true))
        #expect(v.bezelColor == BubbleColor(0, 0, 0, 0.84) && v.textColor == BubbleColor(1, 1, 1))
    }
    @Test func customRGBAAndTimingsPersistAndClamp() throws {
        var v = BubbleOptions(); v.paragraphDelay = 3.4; v.fadeDuration = 1.22
        v.customBubbleColors = true
        v.theme = .dark; v.rippleOnArrival = false
        #expect(!v.showsArrivalRipple(reduceMotion: false))
        v.bezelColor = BubbleColor(0.2, 0.6, 0.8, 0.42); v.textColor = BubbleColor(1, 0.4, 0.7, 0.75)
        let decoded = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(v)); #expect(decoded.normalized == v)
        #expect(v.effectiveFadeDuration(reduceMotion: false) == 1.22 && v.effectiveFadeDuration(reduceMotion: true) == 0)
        v.fadeDuration = -0.2; v.paragraphDelay = 60; v.textColor = BubbleColor(4, -1, 0.1, 5)
        #expect(v.normalized.fadeDuration == 0 && v.normalized.paragraphDelay == 5)
        #expect(v.normalized.textColor == BubbleColor(1, 0, 0.1, 1))
    }
    @Test func appThemeUsesTheSystemOnlyInAutomaticMode() {
        var options = BubbleOptions()
        let light = options.forDisplay(systemDark: false)
        let dark = options.forDisplay(systemDark: true)
        #expect(light.bezelColor.red > light.textColor.red)
        #expect(dark.bezelColor.red < dark.textColor.red)
        options.theme = .light
        #expect(options.forDisplay(systemDark: true).bezelColor == light.bezelColor)
        options.theme = .dark
        #expect(options.forDisplay(systemDark: false).textColor == dark.textColor)
    }
    @Test func legacyCustomColorsSurviveAndCanBeOverriddenWithoutLosingThem() throws {
        let json = #"{"theme":"unknown","textColor":{"red":0.1,"green":0.7,"blue":0.4,"alpha":1},"seconds":12}"#
        var options = try JSONDecoder().decode(BubbleOptions.self, from: Data(json.utf8))
        let original = options.textColor
        #expect(options.theme == .system && options.customBubbleColors && options.seconds == 12)
        #expect(options.forDisplay(systemDark: false).textColor == original)
        #expect(options.forDisplay(systemDark: true).textColor == original)
        options.customBubbleColors = false
        let saved = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(options))
        #expect(!saved.customBubbleColors && saved.textColor == original)
        #expect(saved.forDisplay(systemDark: true).textColor != original)
    }
    @Test func oldDefaultColorsStartFollowingTheTheme() throws {
        let json = #"{"bezelColor":{"red":0,"green":0,"blue":0,"alpha":0.84},"textColor":{"red":1,"green":1,"blue":1,"alpha":1}}"#
        let options = try JSONDecoder().decode(BubbleOptions.self, from: Data(json.utf8))
        #expect(options.theme == .system && !options.customBubbleColors)
        #expect(options.forDisplay(systemDark: false).bezelColor != options.bezelColor)
    }
    @Test func surfacesPreserveOldDefaultsAndStoreIndependentControls() throws {
        let old = try JSONDecoder().decode(BubbleOptions.self, from: Data("{}".utf8))
        #expect(!old.chatFrostedGlass && !old.bubbleFrostedGlass)
        #expect(old.chatOpacity(dark: false) == 0.98 && old.chatOpacity(dark: true) == 0.94)
        #expect(old.forDisplay(systemDark: false).bezelColor.alpha == 0.96)
        #expect(old.forDisplay(systemDark: true).bezelColor.alpha == 0.84)
        var options = old
        options.chatBackgroundOpacity = 0.23; options.chatFrostedGlass = true
        options.bubbleBackgroundOpacity = 0.47; options.bubbleFrostedGlass = true
        let restored = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(options))
        #expect(restored == options)
        for dark in [false, true] {
            #expect(restored.chatOpacity(dark: dark) == 0.23)
            let display = restored.forDisplay(systemDark: dark)
            #expect(display.bezelColor.alpha == 0.47 && display.bubbleFrostedGlass)
            #expect(display.textColor == old.forDisplay(systemDark: dark).textColor)
        }
    }
    @Test func glassRespectsAccessibilityAndKeepsCustomColorAlphaOnReset() {
        var options = BubbleOptions()
        options.chatFrostedGlass = true; options.bubbleFrostedGlass = true
        #expect(options.chatOpacity(dark: false) == 0.35)
        #expect(options.forDisplay(systemDark: true).bezelColor.alpha == 0.35)
        options.customBubbleColors = true
        options.bezelColor = BubbleColor(0.3, 0.1, 0.2, 0.60)
        options.textColor = BubbleColor(1, 1, 1, 0.85)
        options.bubbleBackgroundOpacity = 0
        #expect(options.forDisplay(systemDark: false).bubbleFrostedGlass)
        #expect(options.forDisplay(systemDark: false).bezelColor.alpha == 0)
        options.bubbleBackgroundOpacity = 1.7
        #expect(!options.forDisplay(systemDark: true).bubbleFrostedGlass)
        options.bubbleBackgroundOpacity = nil
        let restored = options.forDisplay(systemDark: false)
        #expect(restored.bezelColor == options.bezelColor && restored.textColor == options.textColor)
        let accessible = options.forDisplay(systemDark: false, reduceTransparency: true)
        #expect(!accessible.bubbleFrostedGlass && accessible.bezelColor.alpha == 1)
        #expect(options.chatOpacity(dark: true, reduceTransparency: true) == 1)
        #expect(options.bubbleFrostedGlass && options.bezelColor.alpha == 0.60)
        options.chatBackgroundOpacity = -0.5
        #expect(options.normalized.chatBackgroundOpacity == 0)
    }
    @Test func blurStrengthIsIndependentOfTintAndSurvivesTemporaryOverrides() throws {
        let legacy = Data(#"{"chatFrostedGlass":true,"bubbleFrostedGlass":true}"#.utf8)
        var options = try JSONDecoder().decode(BubbleOptions.self, from: legacy)
        #expect(options.effectiveChatBlurStrength(dark: false) == 1)
        #expect(options.forDisplay(systemDark: true).bubbleBlurStrength == 1)
        options.chatBlurStrength = 0.24; options.bubbleBlurStrength = 0.71
        options.chatBackgroundOpacity = 0; options.bubbleBackgroundOpacity = 0
        options = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(options))
        for dark in [false, true] {
            #expect(options.effectiveChatBlurStrength(dark: dark) == 0.24)
            let visible = options.forDisplay(systemDark: dark)
            #expect(visible.bubbleBlurStrength == 0.71 && visible.bezelColor.alpha == 0)
            #expect(options.effectiveChatBlurStrength(dark: dark, reduceTransparency: true) == 0)
            #expect(!options.forDisplay(systemDark: dark, reduceTransparency: true).bubbleFrostedGlass)
        }
        options.chatFrostedGlass = false; options.bubbleFrostedGlass = false
        #expect(options.effectiveChatBlurStrength(dark: false) == 0)
        #expect(!options.forDisplay(systemDark: false).bubbleFrostedGlass)
        options.chatFrostedGlass = true; options.bubbleFrostedGlass = true
        options.chatBackgroundOpacity = 1; options.bubbleBackgroundOpacity = 1
        #expect(options.effectiveChatBlurStrength(dark: false) == 0)
        #expect(!options.forDisplay(systemDark: false).bubbleFrostedGlass)
        #expect(options.chatBlurStrength == 0.24 && options.bubbleBlurStrength == 0.71)
        options.bubbleBackgroundOpacity = 0.36; options.bubbleBlurStrength = 0
        let clear = options.forDisplay(systemDark: false)
        #expect(!clear.bubbleFrostedGlass && clear.bezelColor.alpha == 0.36)
    }

    @Test func blurStrengthClampsMalformedLevels() {
        var options = BubbleOptions()
        options.chatBlurStrength = 2; options.bubbleBlurStrength = -1
        #expect(options.normalized.chatBlurStrength == 1 && options.normalized.bubbleBlurStrength == 0)
        options.chatBlurStrength = .infinity; options.bubbleBlurStrength = .nan
        #expect(options.normalized.chatBlurStrength == 1 && options.normalized.bubbleBlurStrength == 1)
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
