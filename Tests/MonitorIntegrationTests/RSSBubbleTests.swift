import Foundation
import Testing
import ChatCore
@testable import BubbleChat
@testable import RSSFeature

struct RSSBubbleTests {
    @Test(arguments: [true, false])
    func publishedDigestRevealsTheWholeSummaryInOrder(animate: Bool) throws {
        let overview = String(repeating: "这是一份较长的概览。", count: 9) + "概览结束。"
        let articles = (1...3).map { number in
            FeedArticle(id: "item-\(number)", feedID: UUID(), source: "测试订阅", title: String(repeating: "较长的标题", count: 8) + "第\(number)条",
                        url: nil, published: nil, body: "正文不属于推送摘要", isFullText: true, truncated: false)
        }
        let response = """
        {"overview":"\(overview)","highlights":[{"article":3,"reason":"首先推荐。"},{"article":1,"reason":"其次推荐。"},{"article":2,"reason":"最后推荐。"}]}
        """
        let digest = try DigestBuilder.build(response, articles: articles, now: Date(timeIntervalSince1970: 0))
        let lines = digest.summary.components(separatedBy: "\n")
        let expected = ["RSS · 3 条更新\n" + lines[0]] + lines.dropFirst()
        var feed = BubbleFeed()
        feed.enqueueRSSDigest(digest, now: 0)
        var finalText: [String] = [], typed = Set<Int>()
        for frame in 0...600 {
            guard feed.hasWork else { break }
            feed.advance(now: Double(frame) / 20, seconds: 1, rate: 32, animate: animate)
            for item in feed.visible {
                let index = item.key.index
                if index == finalText.count { finalText.append(item.text) }
                else if finalText.indices.contains(index), finalText[index] != item.text {
                    #expect(!finalText[index].isEmpty && item.text.hasPrefix(finalText[index]))
                    typed.insert(index)
                    finalText[index] = item.text
                }
            }
        }
        #expect(finalText == expected)
        #expect(typed == (animate ? Set(expected.indices) : []))
        #expect(!feed.hasWork)
    }
}
