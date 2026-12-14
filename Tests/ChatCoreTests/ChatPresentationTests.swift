import Foundation
import CoreGraphics
import Testing
@testable import ChatCore

struct ChatPresentationTests {
    @Test func guideGroupsRepliesAndIndexesIndependentPushes() {
        let question = ChatLine("user", "能解释一下吗？")
        let answer = ChatLine("assistant", "第一条答复")
        let push = ChatLine("assistant", "有新文章", source: .rss)
        let next = ChatLine("user", "下一个问题")
        let date = Date(timeIntervalSince1970: 123)
        let guide = ConversationGuide(lines: [question, answer, push, next], fallbackDates: [push.id: date])
        #expect(guide.entries.map(\.id) == [question.id, push.id, next.id])
        #expect(guide.entries.map(\.reply) == [answer.text, push.text, nil])
        #expect(guide.entries[1].date == date)
        let frames = [question.id: CGRect(x: 0, y: -52, width: 200, height: 36),
                      answer.id: CGRect(x: 0, y: -6, width: 200, height: 170),
                      push.id: CGRect(x: 0, y: 176, width: 200, height: 42)]
        #expect(guide.activeIndex(frames: frames, readingLine: 18, viewportHeight: 200) == 0)
        #expect(guide.activeIndex(frames: frames, readingLine: 170, viewportHeight: 200) == 1)
        #expect(guide.activeIndex(frames: frames, readingLine: 18, viewportHeight: 0) == nil)
    }

    @Test func guideCompressesLongChatsWithoutLosingAnyJumpTarget() {
        let buckets = ConversationGuide.buckets(entryCount: 103, limit: 11)
        #expect(buckets.count == 11)
        #expect(buckets.flatMap { Array($0) } == Array(0..<103))
        #expect(ConversationGuide.buckets(entryCount: 3, limit: 100) == [0..<1, 1..<2, 2..<3])
        #expect(ConversationGuide.buckets(entryCount: 3, limit: 0).isEmpty)
    }

    @Test func guidePreviewUsesLocalTextAndKeepsWholeGraphemes() {
        #expect(ConversationGuide.preview("# 说明\n\n**你好** [文字](https://example.test)", limit: 70, markdown: true) == "说明 你好 文字")
        #expect(ConversationGuide.preview("👩🏽‍💻你好", limit: 2) == "👩🏽‍💻你…")
        #expect(ConversationGuide.preview("  第一行\n 第二行 ", limit: 30) == "第一行 第二行")
    }
    @Test func markdownKeepsBlockStructureAndOnlyWebLinks() throws {
        let parsed = ChatMarkdown("""
        # Title

        > **bold** and *italic*

        1. First
           - Nested `code`

        ```swift
        let n = 1

        print(n)
        ```

        | Name | Value |
        | --- | --- |
        | A | B |

        [web](https://example.test) [local](file:///tmp/test) ![alt](https://example.test/img.png)
        """)
        #expect(parsed.blocks.first?.kind == .heading(1))
        let quote = try #require(parsed.blocks.first(where: { $0.quoteDepth == 1 }))
        #expect(quote.text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        #expect(quote.text.runs.contains { $0.inlinePresentationIntent?.contains(.emphasized) == true })
        #expect(parsed.blocks.contains { $0.marker == "1." && $0.listDepth == 1 })
        #expect(parsed.blocks.contains { $0.marker == "•" && $0.listDepth == 2 })
        #expect(parsed.blocks.contains { $0.kind == .code("swift") && String($0.text.characters).contains("1\n\nprint") })
        #expect(parsed.blocks.filter { if case .cell = $0.kind { return true }; return false }.count == 4)
        let last = try #require(parsed.blocks.last)
        #expect(last.text.runs.compactMap(\.link).map(\.absoluteString) == ["https://example.test"])
        #expect(last.text.runs.allSatisfy { $0.imageURL == nil })
        #expect(String(last.text.characters).contains("alt"))
    }

    @Test func oldSettingsDefaultToBlueAndStoreSeparateAccents() throws {
        let original = try JSONDecoder().decode(BubbleOptions.self, from: Data(#"{"theme":"dark","chatBackgroundOpacity":0.4,"chatFrostedGlass":true}"#.utf8))
        #expect(original.accent(dark: true).blue > original.accent(dark: true).green)
        #expect(original.accent(dark: false).blue > original.accent(dark: false).green)
        var edited = original
        edited.lightAccent = BubbleColor(0.5, 0.2, 0.7)
        edited.darkAccent = BubbleColor(0.9, 0.8, 0.3)
        let restored = try JSONDecoder().decode(BubbleOptions.self, from: JSONEncoder().encode(edited))
        #expect(restored == edited)
        #expect(restored.chatBackgroundOpacity == 0.4 && restored.chatFrostedGlass)
        #expect(restored.forDisplay(systemDark: false).textColor == original.forDisplay(systemDark: false).textColor)
    }

    @Test func unreadMarkerClearsOnlyWhenTheMessageEndIsInTheViewport() {
        // The top of a long reply is visible, but its end still needs scrolling.
        #expect(!UnreadViewport.containsEnd(920, height: 340))
        #expect(UnreadViewport.containsEnd(320, height: 340))
        #expect(UnreadViewport.containsEnd(340, height: 340))
        #expect(!UnreadViewport.containsEnd(-20, height: 340))
        #expect(!UnreadViewport.containsEnd(10, height: 0))
        #expect(!UnreadViewport.containsEnd(.infinity, height: 340))
    }

    @MainActor @Test func unreadHandlesLocalPushesAndRepliesAcrossSessions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try #require(ChatLine.fromPi(["role": "assistant", "timestamp": 1234.0, "content": "first"]))
        let tracker = UnreadMessages(root: root)
        let local = UUID(), linked = UUID()
        tracker.receive(first, sessionName: "a.jsonl")
        tracker.receiveActivity(local, sessionName: nil)
        tracker.receiveActivity(linked, sessionName: "b.jsonl")
        tracker.receive(first, sessionName: "a.jsonl")
        let reopened = UnreadMessages(root: root)
        let firstKey = try #require(first.unreadKey)
        #expect(reopened.entries.map(\.key) == [firstKey, local.uuidString, linked.uuidString])
        reopened.readConversation("b.jsonl", matching: [firstKey])
        #expect(reopened.entries.count == 3)
        reopened.replied(in: "a.jsonl", to: local)
        #expect(reopened.entries.first?.activityID == linked)
        reopened.removedSession("b.jsonl")
        #expect(reopened.entries.count == 1)
        reopened.readActivities([linked])
        #expect(UnreadMessages(root: root).entries.isEmpty)
    }
}
