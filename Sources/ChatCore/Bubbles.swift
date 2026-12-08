import Foundation
import CoreGraphics

public enum BubbleAnchor: String, Codable, CaseIterable { case topLeft, topCenter, topRight, bottomLeft, bottomCenter, bottomRight }
public enum BubbleFlow: String, Codable { case upward, downward }
public struct BubbleOptions: Codable, Equatable {
    public var anchor: BubbleAnchor = .bottomLeft
    public var flow: BubbleFlow = .upward
    public var seconds: Double = 6
    public var fontSize: Double = 24
    public init() {}
    public var normalized: Self {
        var copy = self
        copy.seconds = min(30, max(1, seconds)); copy.fontSize = min(36, max(16, fontSize))
        return copy
    }
}

/// Keyed by message + segment. A corrected or repeated RPC snapshot never replays an expired bubble.
public struct BubbleFeed {
    public struct Key: Hashable { public let message: UUID; public let index: Int }
    public struct Item { public let key: Key; public var text: String; public var complete: Bool; public var since: TimeInterval? }
    public private(set) var visible: [Item] = [] // oldest first
    private var waiting: [Item] = [], knownCounts: [UUID: Int] = [:]
    private var lastAdmission: TimeInterval = -.infinity
    public init() {}
    public var hasWork: Bool { !visible.isEmpty || !waiting.isEmpty }
    public mutating func update(_ message: UUID, text: String, final: Bool, now: TimeInterval) {
        let pieces = Self.parts(text, final: final)
        let oldCount = knownCounts[message] ?? 0
        func revise(_ items: inout [Item]) {
            items.removeAll { $0.key.message == message && $0.key.index >= pieces.count }
            for i in items.indices where items[i].key.message == message {
                let p = pieces[items[i].key.index]
                if items[i].text != p.0 || items[i].complete != p.1 { items[i].since = now }
                items[i].text = p.0; items[i].complete = p.1
            }
        }
        revise(&visible); revise(&waiting)
        for (i, p) in pieces.enumerated() where i >= oldCount {
            waiting.append(Item(key: Key(message: message, index: i), text: p.0, complete: p.1, since: nil))
        }
        if final { knownCounts.removeValue(forKey: message) } else { knownCounts[message] = pieces.count }
    }
    public mutating func finishOpen(now: TimeInterval) {
        for i in visible.indices where !visible[i].complete { visible[i].complete = true; visible[i].since = now }
        for i in waiting.indices { waiting[i].complete = true }; knownCounts.removeAll()
    }
    public mutating func advance(now: TimeInterval, seconds: Double) {
        visible.removeAll { $0.complete && now - ($0.since ?? now) >= seconds }
        guard visible.count < 3, !waiting.isEmpty, visible.isEmpty || now - lastAdmission >= 0.32 else { return }
        var item = waiting.removeFirst(); item.since = now; visible.append(item); lastAdmission = now
    }
    // Split on line endings, sentence endings and a grapheme-safe length bound. Periods inside decimals or URLs are not forced boundaries.
    static func parts(_ text: String, final: Bool) -> [(String, Bool)] {
        var result: [(String, Bool)] = [], buffer = "", length = 0
        func flush(_ done: Bool) {
            let s = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { result.append((s, done)) }; buffer = ""; length = 0
        }
        for c in text {
            if c.isNewline { flush(true); continue }
            if c.isWhitespace && buffer.last == "." { flush(true) }
            buffer.append(c); length += 1
            if "。！？!?".contains(c) || length >= 52 || (length >= 36 && c.isWhitespace) { flush(true) }
        }
        flush(final); return result
    }
}

/// AppKit coordinates; anchors place the whole stack, flow controls the order within it.
public enum BubbleLayout {
    public static func frames(sizes: [CGSize], screen: CGRect, anchor: BubbleAnchor, flow: BubbleFlow) -> [CGRect] {
        let area = screen.insetBy(dx: 20, dy: 20), gap: CGFloat = 8
        let height = sizes.reduce(CGFloat(0)) { $0 + $1.height } + CGFloat(max(0, sizes.count - 1)) * gap
        var y: CGFloat
        switch anchor { case .topLeft, .topCenter, .topRight: y = max(area.minY, area.maxY - height); default: y = area.minY }
        var frames = Array(repeating: CGRect.zero, count: sizes.count)
        for i in (flow == .upward ? Array(sizes.indices.reversed()) : Array(sizes.indices)) {
            let s = sizes[i], x: CGFloat
            switch anchor { case .topLeft, .bottomLeft: x = area.minX; case .topRight, .bottomRight: x = area.maxX - s.width; default: x = area.midX - s.width / 2 }
            frames[i] = CGRect(x: x.rounded(), y: y.rounded(), width: s.width, height: s.height); y += s.height + gap
        }; return frames
    }
}
