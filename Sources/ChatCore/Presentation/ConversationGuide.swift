import Foundation
import CoreGraphics

/// A local index of the current transcript. Adjacent replies belong to the preceding user turn.
public struct ConversationGuide {
    public struct Entry: Identifiable {
        public let id: UUID
        public let title: String
        public fileprivate(set) var reply: String?
        public let date: Date?
    }

    public let entries: [Entry]
    private let indexByLine: [UUID: Int]

    public init(lines: [ChatLine], fallbackDates: [UUID: Date] = [:]) {
        var entries: [Entry] = [], index: [UUID: Int] = [:]
        var pendingUser: Int?
        for line in lines {
            let date = line.sentAt ?? fallbackDates[line.id]
            if line.role == "user" {
                pendingUser = entries.count
                entries.append(Entry(id: line.id, title: line.text, date: date))
                index[line.id] = pendingUser
            } else if line.source == nil, line.role == "assistant", let turn = pendingUser {
                if entries[turn].reply == nil, !line.text.isEmpty { entries[turn].reply = line.text }
                index[line.id] = turn
            } else {
                index[line.id] = entries.count
                entries.append(Entry(id: line.id, title: line.source?.label ?? line.agentDisplayName ?? "回复", reply: line.text, date: date))
                pendingUser = nil
            }
        }
        self.entries = entries; indexByLine = index
    }

    /// Pick the message crossing a reading line near the top, or the first below it in a gap.
    public func activeIndex(frames: [UUID: CGRect], readingLine: CGFloat, viewportHeight: CGFloat) -> Int? {
        guard viewportHeight > 0 else { return nil }
        let visible = frames.filter { indexByLine[$0.key] != nil && $0.value.maxY > 0 && $0.value.minY < viewportHeight }
        let row = visible.filter { $0.value.maxY > readingLine }.min { $0.value.minY < $1.value.minY }
            ?? visible.max { $0.value.maxY < $1.value.maxY }
        return row.flatMap { indexByLine[$0.key] }
    }

    /// Keep each tick hit target usable even in a short window with a very long conversation.
    public static func buckets(entryCount: Int, limit: Int) -> [Range<Int>] {
        let slots = min(entryCount, limit)
        guard slots > 0 else { return [] }
        return (0..<slots).map { slot in
            (slot * entryCount / slots)..<((slot + 1) * entryCount / slots)
        }
    }

    public static func preview(_ text: String, limit: Int, markdown: Bool = false) -> String {
        guard limit > 0 else { return "" }
        let source = text.prefix(limit * 4)
        let rendered = markdown ? ChatMarkdown(String(source)).blocks.map { String($0.text.characters) }.joined(separator: " ") : String(source)
        let clean = rendered.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard clean.count > limit || source.endIndex != text.endIndex else { return clean }
        return String(clean.prefix(limit)) + "…"
    }
}
