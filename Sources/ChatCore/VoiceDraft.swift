import Foundation

/// A recognizer revision replaces the complete hypothesis, not a text delta. Bubble boundaries are visual only.
public struct VoiceDraft {
    public static let pause: TimeInterval = 1.05
    private var text = ""
    private var boundaries: [Int] = []
    private var lastVoice: TimeInterval?
    private var breakAfter: Int?
    public init() {}

    public mutating func observe(level: Double, at time: TimeInterval) {
        guard level >= 0.12 else { return }
        if let lastVoice, time - lastVoice >= Self.pause, breakAfter == nil {
            let count = Self.contentCount(text)
            if count > (boundaries.last ?? 0) { breakAfter = count }
        }
        lastVoice = time
    }

    public mutating func replace(with hypothesis: String) {
        let next = String(hypothesis.prefix(VoiceTurn.maxCharacters + 1))
        if let end = breakAfter, Self.contentCount(next) > end {
            boundaries.append(end); breakAfter = nil
        }
        text = next
    }

    // Partial results can insert punctuation or spaces retroactively without adding speech.
    private static func isContent(_ character: Character) -> Bool {
        !character.isWhitespace && !character.isPunctuation
    }
    private static func contentCount(_ value: String) -> Int {
        value.reduce(0) { $0 + (isContent($1) ? 1 : 0) }
    }

    public var bubbles: [String] {
        var result: [String] = [], count = 0, cut = 0, start = text.startIndex
        for index in text.indices where Self.isContent(text[index]) {
            if cut < boundaries.count, count == boundaries[cut] {
                result.append(String(text[start..<index]).trimmingCharacters(in: .whitespacesAndNewlines))
                start = index; cut += 1
            }
            count += 1
        }
        let tail = text[start...].trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }
        return result
    }
}
