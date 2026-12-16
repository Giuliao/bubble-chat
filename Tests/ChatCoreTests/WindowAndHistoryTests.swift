import Foundation
import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import BubbleDesktop

struct WindowAndHistoryTests {
    @MainActor @Test func composerUsesContainerFocusWithoutDisablingTextSelection() {
        let view = ComposerField.makeTextView(text: "草稿")
        let other = NSTextView(frame: .zero)
        #expect(view.isEditable && view.isSelectable)
        #expect(ComposerField.ComposerTextView.ownsFocus(inKeyWindow: true, responder: view, textView: view))
        #expect(!ComposerField.ComposerTextView.ownsFocus(inKeyWindow: false, responder: view, textView: view))
        #expect(!ComposerField.ComposerTextView.ownsFocus(inKeyWindow: true, responder: other, textView: view))
    }

    @MainActor @Test func draftUpdatesKeepTheNativeSelection() {
        let view = ComposerField.makeTextView(text: "草稿左右")
        view.setSelectedRange(NSRange(location: 1, length: 2))
        ComposerField.sync("草稿左右", to: view)
        #expect(view.selectedRange() == NSRange(location: 1, length: 2))
        ComposerField.sync("另一条草稿", to: view)
        #expect(view.string == "另一条草稿")
        #expect(view.selectedRange() == NSRange(location: 1, length: 2))
        ComposerField.sync("", to: view)
        #expect(view.string.isEmpty && view.selectedRange() == NSRange(location: 0, length: 0))
    }

    @MainActor @Test func oneSelectionSpansMultipleParagraphsAndSurvivesRestyling() {
        let view = NSTextView(frame: .zero)
        view.isEditable = false; view.isSelectable = true
        let source = "第一段\n第二段\n第三段"
        let selection = NSRange(location: 1, length: 8)
        SelectableMessageText.sync(NSAttributedString(string: source), to: view)
        view.setSelectedRange(selection)
        SelectableMessageText.sync(NSAttributedString(string: source, attributes: [.foregroundColor: NSColor.labelColor]), to: view)
        #expect(view.selectedRange() == selection)
        #expect((view.string as NSString).substring(with: view.selectedRange()) == "一段\n第二段\n第")
    }

    @Test func resizeEnlargesFromTheCornerAndStopsAtOriginalMinimum() {
        let minimum = ChatWindowSizing.minimum
        let start = CGRect(x: -550, y: 83, width: 710, height: 460)
        let expanded = ChatWindowSizing.bottomRightFrame(from: start, delta: CGPoint(x: 85, y: -55))
        #expect(expanded.width == 795 && expanded.height == 515)
        #expect(expanded.minX == start.minX && expanded.maxY == start.maxY)
        let clamped = ChatWindowSizing.bottomRightFrame(from: start, delta: CGPoint(x: -900, y: 900))
        #expect(clamped.size == minimum)
        #expect(minimum == CGSize(width: 386, height: 280))
        #expect(clamped.minX == start.minX && clamped.maxY == start.maxY)
    }

    @Test func resizeArcStaysBetweenWindowAndComposerBorders() {
        for size in [ChatWindowSizing.minimum, CGSize(width: 720, height: 500)] {
            let window = CGRect(origin: .zero, size: size)
            let side = ChatResizeArc.hitSide
            let grip = CGRect(x: size.width - side, y: size.height - side, width: side, height: side)
            let stroke = ChatResizeArc().path(in: grip).strokedPath(ChatResizeArc.strokeStyle)
            let bounds = stroke.boundingRect
            let composerInset = ChatWindowSizing.composerInset
            // Include a one-point safety margin on both sides of the stroke.
            let shellInterior = RoundedRectangle(cornerRadius: ChatWindowSizing.cornerRadius - 2)
                .path(in: window.insetBy(dx: 2, dy: 2))
            let composer = RoundedRectangle(cornerRadius: ChatWindowSizing.composerCornerRadius + 1)
                .path(in: CGRect(x: composerInset - 1, y: size.height - composerInset - 61,
                                 width: size.width - 2 * composerInset + 2, height: 62))
            #expect(!bounds.isEmpty && grip.contains(bounds))
            let stepsX = Int(ceil(bounds.width * 4)), stepsY = Int(ceil(bounds.height * 4))
            var strokePixels = 0, spills = 0
            for x in 0...stepsX {
                for y in 0...stepsY {
                    let point = CGPoint(x: bounds.minX + CGFloat(x) / 4, y: bounds.minY + CGFloat(y) / 4)
                    guard stroke.contains(point) else { continue }
                    strokePixels += 1
                    if !shellInterior.contains(point) || composer.contains(point) { spills += 1 }
                }
            }
            #expect(strokePixels > 0 && spills == 0)
        }
    }

    @MainActor @Test func panelRejectsUndersizedNativeAndProgrammaticFrames() {
        _ = NSApplication.shared
        let minimum = ChatWindowSizing.minimum
        let panel = ChatPanel(contentRect: CGRect(x: 150, y: 160, width: 540, height: 390))
        panel.installContent(NSView())
        #expect(panel.contentMinSize == minimum)
        #expect(panel.delegate === panel)
        let narrow = CGSize(width: 140, height: 390)
        let short = CGSize(width: 540, height: 92)
        #expect(panel.windowWillResize(panel, to: narrow) == CGSize(width: minimum.width, height: 390))
        #expect(panel.windowWillResize(panel, to: short) == CGSize(width: 540, height: minimum.height))
        panel.setFrame(CGRect(x: 150, y: 160, width: 140, height: 92), display: false)
        #expect(panel.frame.size == minimum)
        panel.setFrame(CGRect(x: 150, y: 160, width: 560, height: 410), display: false, animate: false)
        #expect(panel.frame.size == CGSize(width: 560, height: 410))
        panel.setFrame(CGRect(x: 150, y: 360, width: 160, height: 120), display: false, animate: false)
        #expect(panel.frame.size == minimum)
    }

    @Test func dragCoversTitleAndWhitespaceButNotControlsEdgesOrBody() {
        for size in [ChatWindowSizing.minimum, CGSize(width: 720, height: 500)] {
            let middle = size.height - ChatWindowSizing.titleHeight / 2
            #expect(ChatWindowSizing.canDragTitle(at: CGPoint(x: 24, y: middle), in: size))
            #expect(ChatWindowSizing.canDragTitle(at: CGPoint(x: size.width - 121, y: middle), in: size))
            #expect(!ChatWindowSizing.canDragTitle(at: CGPoint(x: size.width - 40, y: middle), in: size))
            #expect(!ChatWindowSizing.canDragTitle(at: CGPoint(x: 2, y: middle), in: size))
            #expect(!ChatWindowSizing.canDragTitle(at: CGPoint(x: 60, y: size.height - 2), in: size))
            #expect(!ChatWindowSizing.canDragTitle(at: CGPoint(x: 60, y: size.height - 49), in: size))
        }
    }

    @Test func legacyTranscriptRecoversOnlyKnownMessageDates() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = SessionArchive(root: root), file = try archive.makeEmpty()
        let id = UUID()
        let userDate = Date(timeIntervalSince1970: 1_700_000_000)
        let pushDate = userDate.addingTimeInterval(3600)
        let encoded = try [
            ["type": "session"],
            ["type": "message", "id": "one", "message": ["role": "user", "content": "Hello", "timestamp": userDate.timeIntervalSince1970 * 1000]],
            ["type": "custom_message", "id": "two", "parentId": "one", "customType": "bubble-delivery", "content": "Digest",
             "timestamp": ISO8601DateFormatter().string(from: pushDate), "details": ["id": id.uuidString, "source": "rss"]]
        ].map { try JSONSerialization.data(withJSONObject: $0) }
        let bytes = Data(encoded.flatMap { Array($0) + [10] })
        try bytes.write(to: file)
        let history = try #require(archive.conversation(named: file.lastPathComponent))
        #expect(try archive.preview(history).map(\.sentAt) == [userDate, pushDate])
        let previous = [ChatLine("user", "Hello"), ChatLine("assistant", "Digest", source: .rss, id: id), ChatLine("assistant", "Codex legacy")]
        #expect(try JSONDecoder().decode([ChatLine].self, from: JSONEncoder().encode(previous)) == previous)
        try archive.saveCanonical(previous, for: file)
        let restored = try archive.preview(history)
        #expect(restored.map(\.sentAt) == [userDate, pushDate, nil])
        #expect(restored.map(\.id) == previous.map(\.id))
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test func trashMovesOnlyTheSelectedHistoryAndProtectsTheActiveReceipt() throws {
        let fs = FileManager.default, root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = try Configuration.prepare(at: root)
        defer { try? fs.removeItem(at: root) }
        let archive = SessionArchive(root: root)
        let current = try archive.makeEmpty(), history = try archive.makeEmpty()
        try archive.remember(current)
        let entries = try archive.list()
        let active = try #require(entries.first { $0.file.lastPathComponent == current.lastPathComponent })
        let old = try #require(entries.first { $0.file.lastPathComponent == history.lastPathComponent })
        let moved = root.appendingPathComponent("trashed-fixture.jsonl")
        var observed: [URL] = []
        func move(_ url: URL) throws { observed.append(url); try fs.moveItem(at: url, to: moved) }
        #expect(throws: ChatFailure.self) { try archive.trash(active, protecting: nil, move: move) }
        #expect(throws: ChatFailure.self) { try archive.trash(old, protecting: old.file, move: move) }
        let external = root.appendingPathComponent("not-a-session.jsonl")
        try Data().write(to: external)
        let impostor = SavedConversation(file: external, updatedAt: .now)
        #expect(throws: ChatFailure.self) { try archive.trash(impostor, protecting: nil, move: move) }
        #expect(observed.isEmpty)
        try archive.trash(old, protecting: active.file, move: move)
        #expect(observed == [old.file])
        #expect(try archive.list().map(\.file) == [active.file])
        #expect(fs.fileExists(atPath: moved.path))
        #expect(archive.savedActive() == active.file)
    }
}
