import Foundation

/// Key presses toggle recording. A separate confirmation is required to send a draft.
public struct VoiceTurn {
    public enum Phase: Equatable { case idle, recording, processing, preview(String) }
    public enum RecordAction: Equatable { case start, finish, ignored }
    public enum Transcript: Equatable { case ignored, empty, tooLong, ready(String) }
    public static let maxCharacters = 360
    public private(set) var phase: Phase = .idle
    public init() {}

    public mutating func toggleRecording() -> RecordAction {
        switch phase {
        case .idle, .preview: phase = .recording; return .start
        case .recording: _ = finishRecording(); return .finish
        case .processing: return .ignored
        }
    }
    @discardableResult public mutating func finishRecording() -> Bool {
        guard phase == .recording else { return false }
        phase = .processing; return true
    }
    public mutating func complete(_ text: String) -> Transcript {
        guard phase == .recording || phase == .processing else { return .ignored }
        let draft = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !draft.isEmpty else { discard(); return .empty }
        guard draft.count <= Self.maxCharacters else { discard(); return .tooLong }
        phase = .preview(draft)
        return .ready(draft)
    }
    public var confirmedCandidate: String? {
        guard case let .preview(text) = phase else { return nil }
        return text
    }
    public mutating func discard() { phase = .idle }
}
