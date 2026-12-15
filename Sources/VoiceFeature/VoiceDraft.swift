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
    private var activeEnd: TimeInterval?
    private var lastVoice: TimeInterval?
    private var pendingPause = false
    private var resumedAfterPause = false
    private var observedPauseAfter: TimeInterval?
    private var inputEndedAt: TimeInterval?
    public init() {}

    public mutating func observe(level: Double, at time: TimeInterval) {
        guard inputEndedAt == nil else { return }
        advanceClock(to: time)
        if level >= 0.12 {
            if pendingPause { resumedAfterPause = true }
            lastVoice = max(lastVoice ?? time, time)
        }
    }

    /// Decoder latency after Enter is not a pause in the recorded audio.
    public mutating func markInputEnded(at time: TimeInterval) {
        guard inputEndedAt == nil else { return }
        advanceClock(to: time)
        inputEndedAt = time
    }

    private mutating func advanceClock(to time: TimeInterval) {
        if let lastVoice, lastVoice != observedPauseAfter, time - lastVoice >= Self.pause, !active.isEmpty {
            observedPauseAfter = lastVoice
            pendingPause = true
        }
    }

    private mutating func consumePause() { pendingPause = false; resumedAfterPause = false }

    /// The recognizer can resume with just the newest phrase. Reconcile before either display or send.
    public mutating func replace(with hypothesis: String, segments: [Segment] = [], final: Bool = false, receivedAt: TimeInterval? = nil) {
        if let receivedAt { advanceClock(to: min(receivedAt, inputEndedAt ?? receivedAt)) }
        guard !hypothesis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // Only the HUD clips its preview. The complete draft must reach VoiceTurn's length validation.
        let display = hypothesis
        let length = display.utf16.count
        let timed = segments.filter { $0.offset >= 0 && $0.offset < length && $0.duration > 0 && $0.duration.isFinite && $0.start >= 0 && $0.start.isFinite }
        let marks = Self.pauseBoundaries(timed).compactMap { segment -> (String.Index, TimeInterval)? in
            guard segment.offset > 0,
                  let index = String.Index(utf16Offset: segment.offset, in: display).samePosition(in: display) else { return nil }
            return (index, segment.start)
        }
        let whollyNew = timed.first.map { segment in
            activeEnd.map { segment.start - $0 >= Self.pause } ?? false
        } ?? false
        var start = display.startIndex
        var matchedPrefix = false
        let comparison = Content(display[...])
        // Some snapshots only cover the last few bubbles. Remove whatever frozen
        // prefix the recognizer included without reopening those bubbles.
        let startsAtActive = timed.first.map { segment in
            activeStart.map { $0 > 0.20 && abs(segment.start - $0) <= 0.20 } ?? false
        } ?? false
        if !whollyNew, !startsAtActive {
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
        }
        // A replay of just the already-frozen prefix must not empty the active bubble.
        guard start < display.endIndex else { return }
        func timing(from index: String.Index) -> (TimeInterval?, TimeInterval?) {
            let offset = index.utf16Offset(in: display)
            let first = timed.first { $0.offset >= offset }
            return (first?.start, first == nil ? nil : timed.last.map { $0.start + $0.duration })
        }
        let (newStart, newEnd) = timing(from: start)
        if let activeStart, let newEnd, newEnd <= activeStart { return } // an older snapshot replayed
        let startsAfterPause = newStart.map { start in activeEnd.map { start - $0 >= Self.pause } ?? false } ?? false
        let correctsSamePhrase = newStart.map { start in activeStart.map { abs(start - $0) <= 0.20 } ?? false } ?? false
        let local = Content(display[start...]), previous = Content(active[...]).characters
        // A final snapshot may rewrite older text. If its scope is ambiguous, keep the
        // assembled draft rather than replacing the last phrase with a second copy of it all.
        if final, !frozen.isEmpty, !matchedPrefix, !pendingPause, !startsAfterPause, !correctsSamePhrase {
            guard !previous.isEmpty, local.characters.starts(with: previous) || previous.starts(with: local.characters) else { return }
        }
        var cuts = marks.map { $0.0 }.filter { $0 > start }
        if startsAfterPause, !active.isEmpty {
            // Even a multi-phrase snapshot can begin after all previously recognized audio.
            freeze(active); activeStart = nil; activeEnd = nil; consumePause()
        } else if cuts.isEmpty, pendingPause, !active.isEmpty {
            if local.characters == previous || (correctsSamePhrase && !resumedAfterPause) {
                if local.characters == previous || final || !previous.starts(with: local.characters) {
                    rememberActive(String(display[start...]), start: newStart, end: newEnd)
                }
                return
            }
            if let end = local.after(previous), end < display.endIndex {
                cuts = [end]
            } else if !local.characters.isEmpty, !previous.starts(with: local.characters) {
                // A new phrase arrived before the input level reported resumed speech.
                freeze(active); activeStart = nil; activeEnd = nil; consumePause()
            } else { return } // stale/shortened partial for the previous phrase
        }

        for cut in cuts {
            freeze(String(display[start..<cut]))
            start = cut; activeStart = nil; activeEnd = nil; consumePause()
        }
        let (remainingStart, remainingEnd) = timing(from: start)
        rememberActive(String(display[start...]), start: remainingStart, end: remainingEnd)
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

    private mutating func rememberActive(_ value: String, start: TimeInterval?, end: TimeInterval?) {
        active = value.trimmingCharacters(in: .whitespacesAndNewlines)
        activeStart = start ?? activeStart
        activeEnd = end ?? activeEnd
    }

    /// Uses the same reconciled phrases as the HUD, without the display limit.
    public var transcript: String { (frozen + [active]).filter { !$0.isEmpty }.joined(separator: " ") }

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
