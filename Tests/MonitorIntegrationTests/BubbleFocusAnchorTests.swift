import Foundation
import Testing
import ChatCore
@testable import BubbleChat

@MainActor struct BubbleFocusAnchorTests {
    private final class Focus: BubbleFocusSampling {
        var current = CGRect(x: 120, y: 80, width: 160, height: 30)
        var responds = true
        private(set) var ready = false
        private(set) var reads = 0
        private var sampled: CGRect?
        func reset() { ready = false; sampled = nil }
        func sample(_ placement: BubblePlacement, now: TimeInterval) {
            reads += 1
            if responds { sampled = current; ready = true }
        }
        func frame(primaryTop: CGFloat) -> CGRect? { sampled }
    }

    // Drive the production slot/anchor handshake without real AX permissions or wall-clock waits.
    @Test(arguments: [1.5, 3.0])
    func nextParagraphAcquiresNewFocusAfterLastFade(delay: Double) {
        let focus = Focus(), anchor = BubbleFocusAnchor(sampler: focus)
        anchor.setPlacement(.focusedElement)
        var feed = BubbleFeed()
        feed.update(UUID(), text: "甲\n\n乙", final: true, now: 0)
        func draw(_ now: Double) -> CGRect? {
            feed.advance(now: now, seconds: 1, animate: false, paragraphDelay: delay, fadeDuration: 0.5,
                         canStartStack: { anchor.canStartStack(now: now) })
            return feed.visible.isEmpty ? nil : anchor.frame(primaryTop: 800, now: now, holdWhileVisible: true)
        }
        let original = focus.current
        #expect(draw(0) == original)
        let reads = focus.reads
        focus.current = original.offsetBy(dx: 500, dy: 200)
        #expect(draw(1.25) == original)
        #expect(feed.visible.first?.opacity == 0.5)
        #expect(focus.reads == reads)
        if delay > 1.5 {
            #expect(draw(1.5) == nil && feed.hasWork)
            #expect(focus.reads == reads)
            focus.current = focus.current.offsetBy(dx: 50, dy: 50)
        }
        // Also covers retiring the final visible row and admitting another in the same tick.
        #expect(draw(delay) == focus.current)
        #expect(feed.visible.map(\.text) == ["乙"])
    }

    @Test func overlappingMessagesStayTogetherAndSwitchAppliesWhileVisible() {
        let focus = Focus(), anchor = BubbleFocusAnchor(sampler: focus)
        anchor.setPlacement(.focusedElement)
        var feed = BubbleFeed()
        func draw(_ now: Double, hold: Bool = true) -> CGRect? {
            feed.advance(now: now, seconds: 1, animate: false, canStartStack: { anchor.canStartStack(now: now) })
            return anchor.frame(primaryTop: 800, now: now, holdWhileVisible: hold)
        }
        let original = focus.current
        feed.update(UUID(), text: "甲", final: true, now: 0)
        #expect(draw(0) == original)
        focus.current = original.offsetBy(dx: 300, dy: 100)
        feed.update(UUID(), text: "乙", final: true, now: 0.5)
        #expect(draw(0.5) == original && feed.visible.count == 2)
        #expect(draw(1) == original && feed.visible.map(\.text) == ["乙"])
        #expect(draw(1.1, hold: false) == focus.current)
        let lastShown = focus.current
        focus.current = original
        #expect(draw(1.2) == lastShown)
        anchor.setPlacement(.focusedWindow)
        #expect(draw(1.3) == original)
        focus.current = lastShown
        #expect(draw(1.4) == lastShown)
        anchor.setPlacement(.fixed)
        #expect(draw(1.45) == nil)
    }

    @Test func timedOutFallbackStaysPutUntilNextStack() {
        let focus = Focus(), anchor = BubbleFocusAnchor(sampler: focus)
        anchor.setPlacement(.focusedElement)
        focus.responds = false
        #expect(!anchor.canStartStack(now: 0))
        #expect(anchor.canStartStack(now: 0.25))
        #expect(anchor.frame(primaryTop: 800, now: 0.25, holdWhileVisible: true) == nil)
        focus.responds = true
        focus.sample(.focusedElement, now: 0.3) // Late result for the first stack.
        #expect(anchor.frame(primaryTop: 800, now: 1, holdWhileVisible: true) == nil)
        #expect(anchor.canStartStack(now: 2))
        #expect(anchor.frame(primaryTop: 800, now: 2, holdWhileVisible: true) == focus.current)
    }
}
