import Testing
import ChatCore

struct VoiceDraftTests {
    @Test func longerSilenceSplitsOnResumedSpeechAndRetainsEarlierText() {
        var draft = VoiceDraft()
        draft.observe(level: 0.4, at: 1)
        draft.replace(with: "先记一条")
        draft.observe(level: 0, at: 3)
        #expect(draft.bubbles == ["先记一条"])
        draft.observe(level: 0.4, at: 4)
        draft.replace(with: "先记一条")
        #expect(draft.bubbles == ["先记一条"])
        draft.replace(with: "先记一条再记一条")
        #expect(draft.bubbles == ["先记一条", "再记一条"])
        draft.observe(level: 0.4, at: 6)
        draft.replace(with: "先记一条再记一条还有下一句")
        #expect(draft.bubbles == ["先记一条", "再记一条", "还有下一句"])
    }

    @Test func aPunctuationCorrectionDoesNotStartAnEmptyOrMisalignedBubble() {
        var draft = VoiceDraft()
        draft.observe(level: 0.5, at: 1)
        draft.replace(with: "你好世界")
        draft.observe(level: 0.5, at: 3)
        draft.replace(with: "你好，世界。")
        #expect(draft.bubbles == ["你好，世界。"])
        draft.replace(with: "你好，世界。再见")
        #expect(draft.bubbles == ["你好，世界。", "再见"])
    }

    @Test func shorterPausesStayInOneBubbleAndRevisionsReplaceText() {
        var draft = VoiceDraft()
        draft.observe(level: 0.5, at: 1)
        draft.replace(with: "Turn ride")
        draft.observe(level: 0.5, at: 1.8)
        draft.replace(with: "Turn right here")
        #expect(draft.bubbles == ["Turn right here"])
    }

    @Test func displayBoundDoesNotTurnAnOverlongDraftIntoASendableMessage() {
        let long = String(repeating: "🫧", count: VoiceTurn.maxCharacters + 20)
        var draft = VoiceDraft(), turn = VoiceTurn()
        draft.replace(with: long)
        #expect(draft.bubbles.first?.count == VoiceTurn.maxCharacters + 1)
        _ = turn.toggleRecording(); _ = turn.requestSend()
        let result = turn.complete(long)
        let candidate = turn.takeSendCandidate()
        #expect(result == .tooLong && candidate == nil)
    }
}
