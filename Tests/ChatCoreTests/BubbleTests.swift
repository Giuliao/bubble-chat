import Foundation
import CoreGraphics
import Testing
@testable import ChatCore

struct BubbleTests {
    @Test func streamingAndLifetime() {
        var feed = BubbleFeed(); let id = UUID()
        feed.update(id, text: "第一句。\n\n半", final: false, now: 0); feed.advance(now: 0, seconds: 2, animate: false)
        feed.advance(now: 0.4, seconds: 2, animate: false); #expect(feed.visible.map(\.text) == ["第一句。", "半"])
        feed.advance(now: 3, seconds: 2, animate: false); #expect(feed.visible.map(\.text) == ["半"])
        feed.update(id, text: "第一句。\n\n完整", final: true, now: 4); feed.advance(now: 4, seconds: 2, animate: false)
        #expect(feed.visible.map(\.text) == ["完整"]); feed.advance(now: 6, seconds: 2); #expect(!feed.hasWork)
    }
    @Test func fastStreamQueuesWithoutDropping() {
        var feed = BubbleFeed(); let texts = (1...8).map { "句子\($0)" }
        feed.update(UUID(), text: texts.joined(separator: "\n\n"), final: true, now: 0)
        var seen = [String]()
        for tick in 0...150 {
            feed.advance(now: Double(tick) / 10, seconds: 2, animate: false); #expect(feed.visible.count <= 3)
            for item in feed.visible where !seen.contains(item.text) { seen.append(item.text) }
        }
        #expect(seen == texts); #expect(!feed.hasWork)
    }
    @Test func interruptionReleasesUnfinishedBubble() {
        var f = BubbleFeed(); f.update(UUID(), text: "未完成", final: false, now: 0); f.advance(now: 0, seconds: 1)
        f.finishOpen(now: 4); f.advance(now: 4, seconds: 1, animate: false); f.advance(now: 4.5, seconds: 1); #expect(f.hasWork)
        f.advance(now: 5.1, seconds: 1); #expect(!f.hasWork)
    }
    @Test func positionsAndBothFlowsAreIndependent() {
        let screen = CGRect(x: -1000, y: 45, width: 1000, height: 600), sizes = [CGSize(width: 77, height: 40), CGSize(width: 245, height: 56)]
        for anchor in BubbleAnchor.allCases {
            for flow in [BubbleFlow.upward, .downward] {
                let f = BubbleLayout.frames(sizes: sizes, screen: screen, anchor: anchor, flow: flow)
                #expect(f.allSatisfy { screen.contains($0) }); #expect(!f[0].intersects(f[1]))
                #expect((f[0].minY > f[1].minY) == (flow == .downward))
                let union = f[0].union(f[1]); #expect(anchor.rawValue.hasPrefix("top") ? union.maxY == screen.maxY - 20 : union.minY == screen.minY + 20)
            }
        }
    }
    @Test func settingsRoundTripAndBounds() throws {
        var value = BubbleOptions(); value.anchor = .topRight; value.flow = .downward; value.seconds = 200; value.fontSize = 8
        let copy = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(value)).normalized
        #expect(copy.anchor == .topRight); #expect(copy.flow == .downward); #expect(copy.seconds == 30); #expect(copy.fontSize == 16)
    }
}
