import Foundation
import AppKit
import Testing
@testable import ChatCore
@testable import BubbleDesktop

struct ComposerSupportTests {
    @Test func returnKeyPolicyUsesShiftOrOptionForNewlines() {
        #expect(ComposerField.returnAction(for: []) == .submit)
        #expect(ComposerField.returnAction(for: [.shift]) == .newline)
        #expect(ComposerField.returnAction(for: [.option]) == .newline)
        #expect(ComposerField.returnAction(for: [.shift, .option]) == .newline)
        #expect(ComposerField.returnAction(for: [.command]) == .submit)
        #expect(ComposerField.returnAction(for: [.control]) == .submit)
    }

    @Test func attachmentsRoundTripWithoutChangingPlainMessages() throws {
        let file = ChatAttachment(kind: .file, path: "/tmp/Project/Foo.swift", name: "Foo.swift")
        let image = ChatAttachment(kind: .image, path: "/tmp/shot.png")
        let composed = ChatAttachments.compose(text: "  看看这个  ", attachments: [file, image])
        #expect(composed == "看看这个\n\n**附件**：\n- 文件：`/tmp/Project/Foo.swift`\n- 图片：`/tmp/shot.png`")
        let parts = ChatAttachments.split(composed)
        #expect(parts.body == "看看这个")
        #expect(parts.attachments == [file, image])
        #expect(ChatAttachments.compose(text: "hello", attachments: []) == "hello")

        let attachmentOnly = ChatAttachments.compose(text: "  \n", attachments: [image])
        #expect(attachmentOnly == "**附件**：\n- 图片：`/tmp/shot.png`")
        let splitOnly = ChatAttachments.split(attachmentOnly)
        #expect(splitOnly.body.isEmpty)
        #expect(splitOnly.attachments == [image])

        let literal = "讨论 **附件**：\n- 这不是路径"
        let splitLiteral = ChatAttachments.split(literal)
        #expect(splitLiteral.attachments.isEmpty)
        #expect(splitLiteral.body == literal)
        #expect(ChatAttachments.split("没有附件").attachments.isEmpty)
    }

    @Test func attachmentClassifierDistinguishesFoldersImagesAndFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Folder"), withIntermediateDirectories: true)
        let image = root.appendingPathComponent("Photo.PNG")
        let file = root.appendingPathComponent("notes.md")
        try Data([1, 2, 3]).write(to: image)
        try Data([1]).write(to: file)
        #expect(ChatAttachment(url: root.appendingPathComponent("Folder")).kind == .folder)
        #expect(ChatAttachment(url: image).kind == .image)
        #expect(ChatAttachment(url: file).kind == .file)
    }

    @Test func attachmentStoreCopiesImageDataIntoPrivateDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AttachmentStore(root: root)
        let data = Data([0x89, 0x50, 0x4E, 0x47])
        let id = try #require(UUID(uuidString: "ABCDEF12-3456-7890-ABCD-EF1234567890"))
        let item = try store.storeImage(data, filename: "截图 1.png", id: id)
        #expect(item.kind == .image)
        #expect(item.name == "截图 1.png")
        #expect(item.path.hasPrefix(store.directory.path + "/"))
        #expect(FileManager.default.contents(atPath: item.path) == data)
        let attributes = try FileManager.default.attributesOfItem(atPath: item.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let second = try store.storeImage(data, filename: "截图 1.png")
        #expect(second.path != item.path)
        #expect(second.path.hasSuffix(".png"))
        #expect(throws: ChatFailure.self) { _ = try store.storeImage(Data()) }
        #expect(throws: ChatFailure.self) { _ = try store.storeImage(Data(count: AttachmentStore.maxBytes + 1)) }
    }

    @Test func referenceSearchMatchesNamesSkipsBuildFoldersAndLimitsDepth() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        func touch(_ relative: String) throws {
            let url = root.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(relative.utf8).write(to: url)
        }
        try touch("Sources/Alpha.swift")
        try touch("Sources/Beta.swift")
        try touch("Docs/Guide.md")
        try touch("node_modules/pkg/Alpha.js")
        try touch(".hidden/Secret.swift")
        try touch("Deep/1/2/3/4/5/6/TooDeep.swift")

        let alpha = ReferenceSearch.search(root: root, query: "alpha")
        #expect(alpha.map(\.name) == ["Alpha.swift"])
        let swift = ReferenceSearch.search(root: root, query: "swift")
        #expect(!swift.contains { $0.path.contains("node_modules") || $0.path.contains(".hidden") })
        #expect(!swift.contains { $0.name == "TooDeep.swift" })
        #expect(swift.first?.name == "Alpha.swift")
        #expect(ReferenceSearch.search(root: root, query: "guide").map(\.name) == ["Guide.md"])
        #expect(ReferenceSearch.search(root: root, query: "docs").first?.kind == .folder)
        #expect(ReferenceSearch.search(root: root, query: "", limit: 2).count == 2)
        #expect(ReferenceSearch.search(root: root, query: "alpha", limit: 0).isEmpty)
    }

    @Test func referenceHistoryPersistsRecentItemsAndSearchesLastDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let file = project.appendingPathComponent("ComposerField.swift")
        let folder = project.appendingPathComponent("Sources", isDirectory: true)
        try Data("hello".utf8).write(to: file)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("hi".utf8).write(to: folder.appendingPathComponent("Nested.swift"))

        var history = ReferenceHistory()
        let first = ChatAttachment(kind: .file, path: file.path, name: "ComposerField.swift")
        history.record([first])
        #expect(history.recent == [first])
        #expect(history.searchDirectory == project.path)
        let folderItem = ChatAttachment(url: folder)
        history.record([folderItem, first])
        #expect(history.recent.first == folderItem)
        #expect(Set(history.recent.map(\.path)) == Set([file.path, folder.path]))
        #expect(history.searchDirectory == folder.path)

        try history.save(root: root)
        let loaded = ReferenceHistory.load(root: root)
        #expect(loaded == history)
        #expect(loaded.suggestions(query: "nested").map(\.name) == ["Nested.swift"])
        #expect(loaded.suggestions(query: "composer").contains { $0.name == "ComposerField.swift" })

        var many = ReferenceHistory()
        for index in 0..<(ReferenceHistory.limit + 5) {
            many.record([ChatAttachment(kind: .file, path: "/tmp/file\(index).swift")])
        }
        #expect(many.recent.count == ReferenceHistory.limit)
        #expect(many.recent.first?.name == "file\(ReferenceHistory.limit + 4).swift")
    }

    @Test func composerTextQuotesSelectionsAndDetectsMentionTyping() {
        #expect(ComposerText.quoteBlock("第一行\n第二行") == "> 第一行\n> 第二行")
        #expect(ComposerText.quoteBlock("   ") == "")
        #expect(ComposerText.insertingQuote("引用", into: "") == "> 引用\n\n")
        #expect(ComposerText.insertingQuote("引用", into: "问题") == "问题\n\n> 引用\n\n")
        #expect(ComposerText.insertingQuote("引用", into: "问题\n") == "问题\n\n> 引用\n\n")
        let long = String(repeating: "a", count: ComposerText.quoteLimit + 10)
        let truncated = ComposerText.quoteBlock(long)
        #expect(truncated.contains("已截断"))
        #expect(truncated.hasPrefix("> ") && truncated.count <= ComposerText.quoteLimit + 20)

        #expect(ComposerText.mentionLocation(previous: "", current: "@", caret: 1) == 0)
        #expect(ComposerText.mentionLocation(previous: "看 ", current: "看 @", caret: 3) == 2)
        #expect(ComposerText.mentionLocation(previous: "a", current: "a@", caret: 2) == nil)
        #expect(ComposerText.mentionLocation(previous: "看 @", current: "看 @x", caret: 4) == nil)
        #expect(ComposerText.mentionLocation(previous: "看", current: "看@", caret: 2) == nil)
    }

    @Test func composerMarkdownFindsBasicSpansWithoutRewritingText() throws {
        let source = "# 标题\n**粗体** 和 *斜体* 以及 `code` 和 [链接](https://example.com)\n> 引用\n- 列表\n```swift\nlet x = 1\n```"
        let spans = ComposerMarkdown.spans(in: source)
        let ns = source as NSString
        func texts(_ token: ComposerMarkdown.Token) -> [String] {
            spans.filter { $0.token == token }.map { ns.substring(with: $0.range) }
        }
        #expect(texts(.heading).contains("标题"))
        #expect(texts(.strong).contains("粗体"))
        #expect(texts(.emphasis).contains("斜体"))
        #expect(texts(.inlineCode) == ["code"])
        #expect(texts(.link) == ["链接"])
        #expect(texts(.marker).contains("#"))
        #expect(texts(.marker).contains("> "))
        #expect(texts(.marker).contains("- "))
        #expect(texts(.codeFence).count == 2)
        #expect(texts(.codeBlock) == ["let x = 1"])
        #expect(spans.allSatisfy { NSMaxRange($0.range) <= ns.length })
        // No span may overlap another one.
        let sorted = spans.sorted { $0.range.location < $1.range.location }
        for (left, right) in zip(sorted, sorted.dropFirst()) {
            #expect(NSMaxRange(left.range) <= right.range.location)
        }
    }


    @MainActor @Test func composerGrowsWithLinesAndClampsAtMaximumHeight() {
        let view = ComposerField.makeTextView(text: "一行")
        let single = ComposerField.measuredHeight(of: view, width: 220)
        #expect(single == ComposerField.minHeight)
        view.string = Array(repeating: "一行", count: 4).joined(separator: "\n")
        let four = ComposerField.measuredHeight(of: view, width: 220)
        #expect(four > single && four < ComposerField.maxHeight)
        view.string = Array(repeating: "一行", count: 20).joined(separator: "\n")
        let twenty = ComposerField.measuredHeight(of: view, width: 220)
        #expect(twenty == ComposerField.maxHeight)
    }

    @MainActor @Test func composerTextAppliesMarkdownAttributesAndKeepsPlainText() throws {
        let source = "# 标题\n**粗体** `code`"
        let view = ComposerField.makeTextView(text: source)
        #expect(view.string == source)
        let storage = try #require(view.textStorage)
        let ns = source as NSString
        let headingFont = try #require(storage.attribute(.font, at: ns.range(of: "标题").location, effectiveRange: nil) as? NSFont)
        #expect(headingFont.pointSize == NSFont.systemFontSize + 1)
        let boldFont = try #require(storage.attribute(.font, at: ns.range(of: "粗体").location, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: boldFont).contains(.boldFontMask))
        let codeFont = try #require(storage.attribute(.font, at: ns.range(of: "code").location, effectiveRange: nil) as? NSFont)
        #expect(codeFont.isFixedPitch)
        // Newlines survive sync; highlighting never changes the backing string.
        let multiline = "第一行\n\n**第二行**"
        ComposerField.sync(multiline, to: view)
        #expect(view.string == multiline)
        #expect(storage.length == (multiline as NSString).length)
    }
}
