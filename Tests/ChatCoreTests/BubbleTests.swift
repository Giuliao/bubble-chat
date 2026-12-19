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
        let below = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: secondary, target: element,
                                                            corner: .bottomRight, flow: .downward))
        #expect(below[0].maxY == element.minY - BubbleLayout.gap)
        #expect(below.allSatisfy { $0.maxX == element.maxX })
        #expect(below[0].minY - below[1].maxY == BubbleLayout.gap)
        #expect(BubbleLayout.contextFrames(sizes: sizes, screen: primary, target: element,
                                           corner: .topLeft, flow: .downward) == nil)
    }

    @Test func followCornersSetAlignmentIndependentlyOfStackDirection() throws {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let target = CGRect(x: 300, y: 250, width: 350, height: 200)
        let sizes = [CGSize(width: 140, height: 45), CGSize(width: 185, height: 55)]
        for corner in BubbleFollowCorner.allCases {
            for flow in [BubbleFlow.downward, .upward] {
                let rows = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: screen, target: target, corner: corner, flow: flow))
                let top = corner == .topLeft || corner == .topRight
                let left = corner == .topLeft || corner == .bottomLeft
                let stack = rows[0].union(rows[1])
                #expect(top ? stack.minY == target.maxY + BubbleLayout.gap : stack.maxY == target.minY - BubbleLayout.gap)
                #expect(rows.allSatisfy { left ? $0.minX == target.minX : $0.maxX == target.maxX })
                #expect((rows[0].minY > rows[1].minY) == (flow == .downward))
            }
        }
    }

    @Test func followPositionTriesSidesBeforeOverlappingTheTarget() throws {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let sizes = [CGSize(width: 140, height: 45), CGSize(width: 185, height: 55)]
        let tall = CGRect(x: 245, y: 30, width: 620, height: 640)
        let lateral = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: screen, target: tall, corner: .topLeft, flow: .downward))
        #expect(lateral.allSatisfy { screen.contains($0) && $0.maxX == tall.minX - BubbleLayout.gap })
        #expect(lateral[0].maxY == tall.maxY)
        let onlyRight = CGRect(x: 30, y: 30, width: 700, height: 640)
        let switchedSide = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: screen, target: onlyRight, corner: .topLeft, flow: .downward))
        #expect(switchedSide.allSatisfy { $0.minX == onlyRight.maxX + BubbleLayout.gap })
        let onlyBelow = CGRect(x: 30, y: 350, width: 940, height: 320)
        let switchedEdge = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: screen, target: onlyBelow, corner: .topLeft, flow: .downward))
        #expect(switchedEdge[0].maxY == onlyBelow.minY - BubbleLayout.gap)
        #expect(switchedEdge.allSatisfy { $0.minX == onlyBelow.minX })
        let tight = CGRect(x: 30, y: 30, width: 940, height: 535)
        let noGutter = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: screen, target: tight, corner: .topLeft, flow: .downward))
        #expect(noGutter.allSatisfy { $0.minY >= tight.maxY && screen.contains($0) })
    }

    @Test func followPositionUsesTheChosenInnerCornerWhenNoSideFits() throws {
        let screen = CGRect(x: -800, y: 750, width: 800, height: 500)
        let target = screen.insetBy(dx: 28, dy: 24)
        let sizes = [CGSize(width: 140, height: 45), CGSize(width: 185, height: 55)]
        let top = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: screen, target: target, corner: .topLeft, flow: .downward))
        #expect(top.allSatisfy { target.contains($0) && $0.minX == target.minX + BubbleLayout.gap })
        #expect(top[0].maxY == target.maxY - BubbleLayout.gap)
        let bottom = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: screen, target: target, corner: .bottomRight, flow: .upward))
        #expect(bottom.allSatisfy { target.contains($0) && $0.maxX == target.maxX - BubbleLayout.gap })
        #expect(bottom[0].minY == target.minY + BubbleLayout.gap)
        let fullscreen = try #require(BubbleLayout.contextFrames(sizes: sizes, screen: screen, target: screen, corner: .bottomRight, flow: .upward))
        #expect(fullscreen.allSatisfy { screen.contains($0) })
        #expect(fullscreen[1].minY - fullscreen[0].maxY == BubbleLayout.gap)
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
        #expect(old.placement == .fixed && old.anchor == .bottomRight && old.followCorner == .topLeft && old.lineRevealOnArrival)
        #expect(old.holdFocusWhileVisible && value.holdFocusWhileVisible)
        value.placement = .focusedElement; value.followCorner = .bottomRight; value.lineRevealOnArrival = false
        value.holdFocusWhileVisible = false
        let updated = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(value))
        #expect(updated.placement == .focusedElement && updated.followCorner == .bottomRight && !updated.lineRevealOnArrival)
        #expect(updated.anchor == .topRight && !updated.holdFocusWhileVisible)
    }
}
