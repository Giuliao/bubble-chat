import AppKit
import Testing
@testable import ChatCore
@testable import BubbleDesktop

struct BubbleMarkdownTests {
    @Test func rendersCommonMarkdownToTextAndStyles() throws {
        let pieces = BubbleText.markdown("# 说明\n\n**粗体** *斜体* `code` [链接](https://example.com) ![示意图](https://example.com/sample.png)\n\n> 引用\n> 下一行\n\n- 第一项\n  1. 内层\n- 第二项")
        #expect(pieces.count == 1)
        let text = try #require(pieces.first)
        #expect(text.string == "说明\n粗体 斜体 code 链接 示意图\n│ 引用\n│ 下一行\n• 第一项\n  1. 内层\n• 第二项")
        #expect(text.runs.contains { $0.text == "说明" && $0.style.headingLevel == 1 })
        #expect(text.runs.contains { $0.text == "粗体" && $0.style.bold })
        #expect(text.runs.contains { $0.text == "斜体" && $0.style.italic })
        #expect(text.runs.contains { $0.text == "code" && $0.style.code })
        #expect(text.runs.contains { $0.text == "链接" && $0.style.link })
        #expect(text.runs.contains { $0.text == "示意图" && !$0.style.link })
        #expect(BubbleText.markdown("5. 第五项\n6. 第六项").map(\.string) == ["5. 第五项\n6. 第六项"])
    }

    @MainActor @Test func headingsAndExplicitLeadsHaveSpacingButOrdinaryOpenersStayInline() throws {
        for (source, expected) in [("# 小标题\n后面是说明。", "小标题\n后面是说明。"),
                                   ("**先留一盏灯。** 后面是说明。","先留一盏灯。\n后面是说明。"),
                                   ("**关键词**后面是说明。", "关键词后面是说明。"),
                                   ("先留一盏灯。后面是说明。", "先留一盏灯。后面是说明。") ] {
            let blocks = BubbleText.markdown(source)
            #expect(blocks.map(\.string) == [expected])
            let value = CaptionStack.render(try #require(blocks.first), fontSize: 22, textColor: .black, letterSpacing: 1, lineSpacing: 4)
            let style = try #require(value.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
            #expect((style.paragraphSpacing > 0) == expected.contains("\n"))
            #expect(style.lineSpacing == 4)
        }
    }

    @MainActor @Test func listWrapAlignsWithTextInsteadOfMarkerAndLeavesLiteralCodeAlone() throws {
        for source in ["- 普通项目", "12. 编号项目", "> - 引用中的项目", "```\n• 不是列表\n```"] {
            let content = try #require(BubbleText.markdown(source).first)
            let text = CaptionStack.render(content, fontSize: 22, textColor: .black, letterSpacing: 2, lineSpacing: 3)
            let style = try #require(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
            if source.hasPrefix("```") { #expect(style.headIndent == 0); continue }
            let end = (text.string as NSString).range(of: source.hasPrefix("- ") ? "普通" : source.hasPrefix("12") ? "编号" : "引用").location
            let prefixWidth = text.attributedSubstring(from: NSRange(location: 0, length: end)).size().width
            #expect(abs(style.headIndent - prefixWidth) < 0.01)
            #expect(style.headIndent > style.firstLineHeadIndent)
        }
    }

    @Test func noFormattingSyntaxFlashesDuringStreamingOrTyping() {
        var feed = BubbleFeed(); let id = UUID()
        feed.update(id, text: "**👩🏽‍💻", final: false, now: 0, markdown: true)
        feed.advance(now: 0, seconds: 5)
        #expect(!feed.hasWork)
        feed.update(id, text: "**👩🏽‍💻好**\n\n`unfinished", final: false, now: 0.125, markdown: true)
        feed.advance(now: 0.125, seconds: 5, rate: 8)
        #expect(feed.visible.map(\.text) == ["👩🏽‍💻"])
        #expect(feed.visible.first?.content.runs.first?.style.bold == true)
        feed.advance(now: 0.25, seconds: 5, rate: 8)
        #expect(feed.visible.map(\.text) == ["👩🏽‍💻好"])
        feed.update(id, text: "**👩🏽‍💻好**\n\n`finished`", final: true, now: 0.25, markdown: true)
        feed.advance(now: 0.375, seconds: 5, rate: 8)
        #expect(feed.visible.map(\.text) == ["👩🏽‍💻好", "f"])
    }

    @Test func codeFenceIsIndependentAndKeepsBlankLinesAndLiteralMarkdown() {
        let code = "  let marker = \"**\"\n\n  print(marker)"
        let open = "前言\n~~~swift\n" + code
        var feed = BubbleFeed(); let id = UUID()
        feed.update(id, text: open, final: false, now: 0, markdown: true)
        feed.advance(now: 0, seconds: 5, animate: false)
        #expect(feed.visible.map(\.text) == ["前言"])
        feed.update(id, text: open + "\n~~~", final: false, now: 0.5, markdown: true)
        feed.advance(now: 0.5, seconds: 5, animate: false)
        #expect(feed.visible.map(\.text) == ["前言"])
        feed.update(id, text: open + "\n~~~\n后记", final: true, now: 1, markdown: true)
        feed.advance(now: 1, seconds: 5, animate: false)
        feed.advance(now: 1.5, seconds: 5, animate: false)
        #expect(feed.visible.map(\.text) == ["前言", code, "后记"])
        #expect(feed.visible[1].content.runs.first?.style.code == true)
    }

    @Test func finalizesBufferedTextIfStreamEndsWithoutFinalPacket() {
        var feed = BubbleFeed(); let id = UUID()
        feed.update(id, text: "前段\n\n**尾段**", final: false, now: 0, markdown: true)
        feed.advance(now: 0, seconds: 5, animate: false)
        feed.finishOpen(now: 1)
        feed.advance(now: 1, seconds: 5, animate: false)
        #expect(feed.visible.map(\.text) == ["前段", "尾段"])
    }

    @Test func plainMessagesKeepLiteralSyntax() {
        var feed = BubbleFeed(); let source = "**状态** `error`"
        feed.update(UUID(), text: source, final: true, now: 0, instant: true)
        feed.advance(now: 0, seconds: 5)
        #expect(feed.visible.first?.text == source)
    }

    @MainActor @Test func markdownTableKeepsColumnsEmptyCellsAndFitsBubbleWidth() throws {
        let source = "| 名称 | 说明 | 状态 |\n| --- | --- | --- |\n| 👩🏽‍💻 | **这是一段应该换行的很长说明** | `OK` |\n| 乙 | | 通过 |"
        let pieces = BubbleText.markdown(source)
        #expect(pieces.count == 1)
        let text = try #require(pieces.first)
        let table = try #require(text.table)
        let string = text.string as NSString
        #expect(table.columns == 3)
        #expect(table.rows.map { $0.map { string.substring(with: $0.range) } } == [["名称", "说明", "状态"], ["👩🏽‍💻", "这是一段应该换行的很长说明", "OK"], ["乙", "", "通过"]])
        #expect(text.runs.contains { $0.text == "OK" && $0.style.code })
        #expect(text.runs.contains { $0.text == "名称" && $0.style.bold })
        let rendered = CaptionStack.render(text, fontSize: 16, textColor: .black, letterSpacing: 0, lineSpacing: 2)
        let layout = CaptionStack.layoutTable(table, text: rendered, width: 190)
        #expect(layout.size.width <= 190)
        #expect(layout.rows[0].map(\.frame.minX) == layout.rows[1].map(\.frame.minX))
        #expect(layout.rows[1][1].frame.height > layout.rows[0][1].frame.height)
        var feed = BubbleFeed(); let id = UUID()
        feed.update(id, text: "说明\n\n" + source, final: false, now: 0, markdown: true)
        feed.advance(now: 0, seconds: 5, animate: false)
        #expect(feed.visible.map(\.text) == ["说明"])
        feed.update(id, text: "说明\n\n" + source, final: true, now: 1, markdown: true)
        feed.advance(now: 1, seconds: 5)
        #expect(feed.visible.last?.text == "名")
        #expect(feed.visible.last?.content.table == table)
    }

    @Test func headingAndTableWithoutBlankLinesDoNotDowngradeTheRestOfTheReply() throws {
        let previous = "上段 **已排版**\n\n"
        let heading = "## 想更频繁，可以改这几项"
        let table = "| 参数 | 现值 | 建议 |\n|---|---|---|\n| `randomness` | 0.35 | **0.7–0.8** |"
        let ending = "## 后记\n继续 **有效**"
        let source = previous + heading + "\n" + table
        var feed = BubbleFeed(); let id = UUID()
        feed.update(id, text: source, final: false, now: 0, markdown: true)
        feed.advance(now: 0, seconds: 3, animate: false)
        #expect(feed.visible.map(\.text) == ["上段 已排版"])
        feed.update(id, text: source + "\n" + ending, final: true, now: 1, markdown: true)
        feed.advance(now: 1, seconds: 3, animate: false)
        feed.advance(now: 1.5, seconds: 3, animate: false)
        #expect(feed.visible.map(\.text) == ["上段 已排版", "想更频繁，可以改这几项", "参数\t现值\t建议\nrandomness\t0.35\t0.7–0.8"])
        #expect(feed.visible[1].content.runs.first?.style.headingLevel == 2)
        let renderedTable = try #require(feed.visible.last?.content)
        #expect(renderedTable.table?.columns == 3)
        #expect(renderedTable.runs.contains { $0.text == "randomness" && $0.style.code })
        #expect(renderedTable.runs.contains { $0.text == "0.7–0.8" && $0.style.bold })
        feed.advance(now: 3, seconds: 3, animate: false)
        #expect(feed.visible.last?.text == "后记\n继续 有效")
        #expect(feed.visible.last?.content.runs.contains { $0.text == "有效" && $0.style.bold } == true)
    }

    @Test func separateTablesKeepTheirOwnIdentityAndFencedPipesStayLiteral() {
        let first = "| A | B |\n|---|---|\n| 1 | 2 |"
        let second = "| X | Y | Z |\n|---|---|---|\n| 3 | 4 | 5 |"
        let pieces = BubbleText.markdown(first + "\n\n" + second)
        #expect(pieces.map { $0.table?.columns } == [2, 3])
        let code = BubbleText.markdown("```markdown\n" + first + "\n```")
        #expect(code.map(\.string) == [first])
        #expect(code.count == 1 && code.first?.table == nil)
    }

    @MainActor @Test func usesNativeFontsAndNeverAddsActiveLinksOrAttachments() throws {
        let text = try #require(BubbleText.markdown("# Title\n\n**Bold** *Italic* `Code` [Link](https://example.com)").first)
        let rendered = CaptionStack.render(text, fontSize: 24, textColor: .black, letterSpacing: 2, lineSpacing: 5)
        let ns = rendered.string as NSString
        func attributes(_ word: String) -> [NSAttributedString.Key: Any] {
            rendered.attributes(at: ns.range(of: word).location, effectiveRange: nil)
        }
        let heading = try #require(attributes("Title")[.font] as? NSFont)
        let bold = try #require(attributes("Bold")[.font] as? NSFont)
        let italic = try #require(attributes("Italic")[.font] as? NSFont)
        let code = try #require(attributes("Code")[.font] as? NSFont)
        #expect(heading.pointSize > 24)
        #expect(NSFontManager.shared.traits(of: bold).contains(.boldFontMask))
        #expect(NSFontManager.shared.traits(of: italic).contains(.italicFontMask))
        #expect(code.isFixedPitch)
        #expect((attributes("Link")[.underlineStyle] as? Int) == NSUnderlineStyle.single.rawValue)
        #expect(attributes("Link")[.link] == nil && attributes("Link")[.attachment] == nil)
        #expect((attributes("Code")[.kern] as? CGFloat) == 2)
        #expect((attributes("Bold")[.paragraphStyle] as? NSParagraphStyle)?.lineSpacing == 5)
    }
}
