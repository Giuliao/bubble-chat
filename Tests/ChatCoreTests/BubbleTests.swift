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
    @Test func focusedTargetsSelectTheirDisplayAndKeepRowsOnScreen() throws {
        let primary = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let secondary = CGRect(x: -1000, y: 100, width: 1000, height: 600)
        let element = BubbleLayout.appKitFrame(CGRect(x: -730, y: 310, width: 160, height: 40), primaryTop: primary.maxY)
        #expect(element.minY == 450)
        #expect(BubbleLayout.screenIndex(for: element, screens: [primary, secondary]) == 1)
        let sizes = [CGSize(width: 270, height: 40), CGSize(width: 350, height: 51)]
        let below = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: secondary, target: element, flow: .downward))
        #expect(below[0].maxY == element.minY - BubbleLayout.gap)
        #expect(below[0].midX == element.midX)
        #expect(below[0].minY - below[1].maxY == BubbleLayout.gap)
        let lowElement = CGRect(x: -1000, y: 115, width: 60, height: 35)
        let flipped = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: secondary, target: lowElement, flow: .downward))
        #expect(flipped.allSatisfy { secondary.contains($0) && !$0.intersects(lowElement) })
        #expect(flipped[0].minY > flipped[1].maxY)
        let inside = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: secondary, target: secondary, flow: .upward))
        #expect(inside.allSatisfy { secondary.contains($0) })
        #expect(inside[1].minY > inside[0].maxY)
        #expect(BubbleLayout.contextFrames(sizes: sizes, screen: primary, target: element, flow: .downward) == nil)
    }

    @Test func lineIntroRunsOnceBeforeTypingAndHold() {
        var feed = BubbleFeed()
        feed.update(UUID(), text: "甲\n\n乙", final: true, now: 0)
        func step(_ now: Double, animate: Bool = true) {
            feed.advance(now: now, seconds: 1, animate: animate, paragraphDelay: 2, lineReveal: true)
        }
        step(0)
        #expect(feed.visible.first?.revealsWithLine == true)
        step(0.5)
        #expect(feed.visible.count == 1 && feed.visible[0].text.isEmpty)
        step(0.6)
        #expect(feed.visible.first?.text == "甲")
        step(1.5)
        #expect(feed.visible.first?.text == "甲")
        step(1.7)
        #expect(feed.visible.isEmpty)
        step(2.7)
        #expect(feed.visible.first?.text == "乙" && feed.visible.first?.revealsWithLine == false)
        step(4)
        feed.update(UUID(), text: "减少动态效果", final: true, now: 4)
        step(4, animate: false)
        #expect(feed.visible.first?.text == "减少动态效果" && feed.visible.first?.revealsWithLine == false)
    }

    @Test func settingsRoundTripAndBounds() throws {
        var value = BubbleOptions(); value.anchor = .topRight; value.flow = .downward; value.seconds = 200; value.fontSize = 8
        let copy = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(value)).normalized
        #expect(copy.anchor == .topRight); #expect(copy.flow == .downward); #expect(copy.seconds == 30); #expect(copy.fontSize == 16)
        let old = try JSONDecoder().decode(BubbleOptions.self, from: Data(#"{"anchor":"bottomRight"}"#.utf8))
        #expect(old.placement == .fixed && old.anchor == .bottomRight && old.lineRevealOnArrival)
        value.placement = .focusedElement; value.lineRevealOnArrival = false
        let updated = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(value))
        #expect(updated.placement == .focusedElement && !updated.lineRevealOnArrival)
    }
}
