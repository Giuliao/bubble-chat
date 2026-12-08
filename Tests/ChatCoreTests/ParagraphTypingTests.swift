import Foundation
import Testing
@testable import ChatCore

struct ParagraphTypingTests {
    @Test func paragraphsKeepPunctuationSoftBreaksAndCode() {
        let long = String(repeating: "句。", count: 80) + "\n换行！"
        let text = long + "\r\n \t\r\n\r\n```swift\nlet a = 1\n\nprint(a)\n```\n\n末段"
        let result = BubbleFeed.parts(text, final: false)
        #expect(result.map { $0.0 } == [long, "```swift\nlet a = 1\n\nprint(a)\n```", "末段"])
        #expect(result.map { $0.1 } == [true, true, false]); #expect(BubbleFeed.parts("\n\n  ", final: true).isEmpty)
        #expect(BubbleFeed.parts("尚未结束\n", final: false).first?.1 == false)
        #expect(BubbleFeed.parts("已结束\n\n", final: false).first?.1 == true)
    }
    @Test func bufferedFinalTypesByGraphemeThenStartsHold() {
        var f = BubbleFeed(); let id = UUID(), text = "👨‍👩‍👧‍👧好e\u{301}🇨🇳"
        f.update(id, text: text, final: true, now: 0)
        for n in 0...3 { f.advance(now: Double(n) * 0.125, seconds: 1, rate: 8); #expect(f.visible.first?.text == String(text.prefix(n+1))) }
        f.advance(now: 1.3, seconds: 1, rate: 8); #expect(f.hasWork)
        f.advance(now: 1.38, seconds: 1, rate: 8); #expect(!f.hasWork)
        f.update(id, text: text, final: true, now: 2); #expect(!f.hasWork)
    }
    @Test func streamingAppendsAndCorrectsWithoutRestarting() {
        var f = BubbleFeed(); let id = UUID()
        f.update(id, text: "ab", final: false, now: 0); f.advance(now: 0, seconds: 1, rate: 8)
        f.advance(now: 0.125, seconds: 1, rate: 8); #expect(f.visible.first?.text == "ab")
        let key = f.visible.first?.key
        f.advance(now: 4, seconds: 1, rate: 8); #expect(f.hasWork)
        f.update(id, text: "abxyz", final: false, now: 4); f.advance(now: 4.125, seconds: 1, rate: 8)
        #expect(f.visible.first?.text == "abx")
        f.update(id, text: "abXY\n\n后段", final: true, now: 4.125); f.advance(now: 4.25, seconds: 1, rate: 8)
        #expect(f.visible.first?.text == "abX"); #expect(f.visible.first?.key == key); #expect(f.visible.count == 1)
        f.advance(now: 4.375, seconds: 1, rate: 8); #expect(f.visible.map(\.text) == ["abXY", "后"])
    }
    @Test func oldPreferencesAndInstantStatus() throws {
        let settings = try JSONDecoder().decode(BubbleOptions.self, from: Data(#"{"anchor":"topRight","flow":"downward","seconds":7,"fontSize":20}"#.utf8))
        #expect(settings.anchor == .topRight && settings.seconds == 7 && settings.charactersPerSecond == 32)
        var f = BubbleFeed(); f.update(UUID(), text: "状态：模型暂不可用", final: true, now: 0, instant: true)
        f.advance(now: 0, seconds: 1, rate: 8); #expect(f.visible.first?.text == "状态：模型暂不可用")
    }
}
