import Foundation

/// Keep completed bubbles separate from the recognizer's editable hypothesis.
/// Apple Speech can return either a cumulative snapshot or only the current phrase.
public struct VoiceDraft {
    public static let pause: TimeInterval = 1.05

    public struct Segment: Equatable {
        public let offset: Int // UTF-16 offset in the formatted transcript
        public let start, duration: TimeInterval
        public init(offset: Int, start: TimeInterval, duration: TimeInterval) {
            self.offset = offset; self.start = start; self.duration = duration
        }
    }

    private var frozen: [String] = []
    private var frozenContents: [[Character]] = []
    private var active = ""
    private var activeStart: TimeInterval?
    private var lastVoice: TimeInterval?
    private var pendingPause = false
    public init() {}

    public mutating func observe(level: Double, at time: TimeInterval) {
        guard level >= 0.12 else { return }
        if let previous = lastVoice, time - previous >= Self.pause, !active.isEmpty { pendingPause = true }
        lastVoice = time
    }

    /// Display only. The original final transcript is sent separately, never assembled from bubbles.
    public mutating func replace(with hypothesis: String, segments: [Segment] = [], final: Bool = false) {
        guard !hypothesis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let limit = VoiceTurn.maxCharacters + 1
        let display = String(hypothesis.prefix(limit))
        let marks = Self.pauseBoundaries(segments).compactMap { segment -> (String.Index, TimeInterval)? in
            guard segment.offset > 0, segment.offset < display.utf16.count,
                  let index = String.Index(utf16Offset: segment.offset, in: display).samePosition(in: display) else { return nil }
            return (index, segment.start)
        }
        var start = display.startIndex
        var matchedPrefix = false
        let comparison = Content(display[...])
        // Some snapshots only cover the last few bubbles. Remove whatever frozen
        // prefix the recognizer included without reopening those bubbles.
        for index in frozen.indices {
            let prefix = frozenContents[index...].flatMap { $0 }
            if let end = comparison.after(prefix) {
                start = end; matchedPrefix = true; break
            }
        }
        if !matchedPrefix, let activeStart,
           let (boundary, _) = marks.first(where: { abs($0.1 - activeStart) <= 0.20 }) {
            start = boundary; matchedPrefix = true
        }
        // A final snapshot can revise an older phrase. Without a reliable boundary,
        // leave the preview intact rather than duplicating the authoritative transcript.
        if final, !frozen.isEmpty, !matchedPrefix {
            let before = Content(active[...]).characters
            let after = comparison.characters
            guard !before.isEmpty, after.starts(with: before) || before.starts(with: after) else { return }
        }

        var cuts = marks.map { $0.0 }.filter { $0 > start }
        if pendingPause, !active.isEmpty, cuts.isEmpty {
            let local = Content(display[start...]), previous = Content(active[...]).characters
            if local.characters == previous {
                // Punctuation-only revisions are still the previous phrase.
                rememberActive(String(display[start...])); return
            }
            if let end = local.after(previous), end < display.endIndex {
                cuts = [end]
            } else if !local.characters.isEmpty, !previous.starts(with: local.characters) {
                // New phrase only, not an extension of the old snapshot.
                freeze(active); activeStart = nil; pendingPause = false
            } else { return } // stale/shortened partial for the previous phrase
        }

        for cut in cuts {
            freeze(String(display[start..<cut]))
            start = cut
            activeStart = marks.first { $0.0 == cut }?.1
            pendingPause = false
        }
        // A replay of just the already-frozen prefix must not empty the active bubble.
        if start < display.endIndex { rememberActive(String(display[start...])) }
    }

    private static func pauseBoundaries(_ segments: [Segment]) -> [Segment] {
        // Older Speech engines may report all-zero timestamps for partial results.
        zip(segments, segments.dropFirst()).compactMap { previous, next in
            guard next.offset > previous.offset, previous.duration > 0, next.duration > 0,
                  next.start - (previous.start + previous.duration) >= pause else { return nil }
            return next
        }
    }

    private mutating func freeze(_ value: String) {
        let phrase = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return }
        frozen.append(phrase)
        frozenContents.append(Content(phrase[...]).characters)
    }

    private mutating func rememberActive(_ value: String) {
        active = value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var bubbles: [String] {
        var room = VoiceTurn.maxCharacters + 1
        return (frozen + [active]).compactMap { phrase in
            guard room > 0, !phrase.isEmpty else { return nil }
            let text = phrase.prefix(room)
            room -= text.count
            return String(text)
        }
    }

    private struct Content {
        let characters: [Character]
        private let offsets: [String.Index]
        private let end: String.Index
        init(_ text: Substring) {
            end = text.endIndex
            offsets = text.indices.filter { !text[$0].isWhitespace && !text[$0].isPunctuation }
            characters = offsets.map { text[$0] }
        }
        func after(_ prefix: [Character]) -> String.Index? {
            guard !prefix.isEmpty, characters.starts(with: prefix) else { return nil }
            return prefix.count == offsets.count ? end : offsets[prefix.count]
        }
    }
}
