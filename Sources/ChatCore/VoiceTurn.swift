import Foundation

/// A voice draft can only leave this flow through a separate, successful confirmation.
public struct VoiceTurn {
    public enum Phase: Equatable { case idle, arming, recording, processing, preview(String) }
    public enum Transcript: Equatable { case ignored, empty, tooLong, ready(String) }
    public static let maxCharacters = 360
    public private(set) var phase: Phase = .idle
    public private(set) var held = false
    public private(set) var mayConfirm = false
    public init() {}

    public mutating func pressRecord() -> Bool {
        guard !held else { return false }
        held = true
        switch phase {
        case .idle, .preview: phase = .arming; mayConfirm = false; return true
        default: return false
        }
    }
    public mutating func startRecording() -> Bool {
        guard held, phase == .arming else { return false }
        phase = .recording; return true
    }
    @discardableResult public mutating func releaseRecord() -> Bool {
        held = false
        switch phase {
        case .arming: phase = .idle
        case .recording: return finishRecording()
        case .preview: mayConfirm = true
        default: break
        }
        return false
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
        phase = .preview(draft); mayConfirm = !held
        return .ready(draft)
    }
    public var confirmedCandidate: String? {
        guard mayConfirm, !held, case let .preview(text) = phase else { return nil }
        return text
    }
    public mutating func discard() { phase = .idle; mayConfirm = false }
    public mutating func reset() { discard(); held = false }
}
