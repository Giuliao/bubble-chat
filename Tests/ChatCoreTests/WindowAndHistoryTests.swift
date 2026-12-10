import Foundation
import Testing
@testable import ChatCore
import BubbleDesktop

struct WindowAndHistoryTests {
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
