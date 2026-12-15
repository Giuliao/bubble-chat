import VoiceFeature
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

    @Test func aShortSuffixOnlyHypothesisAfterPauseKeepsEarlierBubble() {
        var draft = VoiceDraft()
        draft.observe(level: 0.4, at: 1)
        draft.replace(with: "先把第一件事情记下来")
        draft.observe(level: 0.4, at: 3)
        draft.replace(with: "好")
        #expect(draft.bubbles == ["先把第一件事情记下来", "好"])
        draft.replace(with: "好的")
        #expect(draft.bubbles == ["先把第一件事情记下来", "好的"])
        draft.replace(with: "先把第一件事情记下来。好的，继续。", final: true)
        #expect(draft.bubbles == ["先把第一件事情记下来", "好的，继续。"])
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

    @Test func audioTimingsSplitEvenWhenBackgroundNoiseMasksThePause() {
        var draft = VoiceDraft()
        draft.observe(level: 0.5, at: 1)
        draft.replace(with: "前一句")
        for tick in 2...20 { draft.observe(level: 0.2, at: 1 + Double(tick) * 0.1) }
        let first = "前一句。 ", second = "再说两句。"
        let segments: [VoiceDraft.Segment] = [
            .init(offset: 0, start: 0.1, duration: 0.4),
            .init(offset: first.utf16.count, start: 1.8, duration: 0.4)
        ]
        draft.replace(with: first + second, segments: segments)
        #expect(draft.bubbles == ["前一句。", second])
        draft.replace(with: "前句啊。 " + second + "好。", segments: segments, final: true)
        #expect(draft.bubbles == ["前一句。", second + "好。"])
    }

    @Test func suffixAndCumulativeSnapshotsDoNotDuplicateSeveralFrozenBubbles() {
        var draft = VoiceDraft()
        draft.observe(level: 0.4, at: 1)
        draft.replace(with: "第一句很长")
        draft.observe(level: 0.4, at: 3)
        draft.replace(with: "第二句")
        draft.observe(level: 0.4, at: 5)
        draft.replace(with: "第三句")
        draft.replace(with: "第二句。第三句继续。")
        draft.replace(with: "第一句很长。第二句。第三句继续。")
        draft.replace(with: "")
        #expect(draft.bubbles == ["第一句很长", "第二句", "第三句继续。"])
    }

    @Test func timingKeepsRepeatedPhrasesInSeparateBubblesWithUTF16Offsets() {
        var draft = VoiceDraft()
        let first = "收到👋。 "
        draft.replace(with: "收到👋")
        let segments: [VoiceDraft.Segment] = [
            .init(offset: 0, start: 0.1, duration: 0.4),
            .init(offset: first.utf16.count, start: 2, duration: 0.4)
        ]
        draft.replace(with: first + "收到👋", segments: segments)
        draft.replace(with: first + "收到👋！", segments: segments, final: true)
        #expect(draft.bubbles == ["收到👋。", "收到👋！"])
    }

    @Test func stalePartialDuringPauseCannotEraseAnExistingPhrase() {
        var draft = VoiceDraft()
        draft.observe(level: 0.4, at: 1)
        draft.replace(with: "前段已经说完")
        draft.observe(level: 0.4, at: 3)
        draft.replace(with: "前段")
        #expect(draft.bubbles == ["前段已经说完"])
        draft.replace(with: "继续")
        #expect(draft.bubbles == ["前段已经说完", "继续"])
    }

    @Test func shorterPausesStayInOneBubbleAndRevisionsReplaceText() {
        var draft = VoiceDraft()
        draft.observe(level: 0.5, at: 1)
        draft.replace(with: "Turn ride")
        draft.observe(level: 0.5, at: 1.8)
        draft.replace(with: "Turn right here")
        #expect(draft.bubbles == ["Turn right here"])
    }

    @Test func phraseOnlyPartialCanArriveBeforeTheMeterNoticesResumedSpeech() {
        var draft = VoiceDraft()
        draft.observe(level: 0.4, at: 1)
        draft.replace(with: "先记下第一段")
        draft.observe(level: 0.02, at: 2.2)
        draft.replace(with: "这是第二段")
        #expect(draft.bubbles == ["先记下第一段", "这是第二段"])
        // Late low-level samples must not reopen the same pause.
        draft.observe(level: 0.02, at: 2.3)
        draft.replace(with: "这是第二段，继续说")
        #expect(draft.bubbles == ["先记下第一段", "这是第二段，继续说"])
    }

    @Test func finalOnlySuffixAndEnterUseTheSameDraftAsTheBubbles() {
        var draft = VoiceDraft(), turn = VoiceTurn()
        _ = turn.toggleRecording()
        draft.observe(level: 0.4, at: 1)
        draft.replace(with: "第一件事已经记下")
        _ = turn.requestSend()
        draft.markInputEnded(at: 3)
        draft.replace(with: "另一件事也记下。", final: true, receivedAt: 5)
        #expect(draft.bubbles == ["第一件事已经记下", "另一件事也记下。"])
        #expect(turn.complete(draft.transcript) == .ready("第一件事已经记下 另一件事也记下。"))
        #expect(turn.takeSendCandidate() == "第一件事已经记下 另一件事也记下。")
    }

    @Test func receivedTimeCatchesAPauseEvenWithoutASilentMeterSample() {
        var draft = VoiceDraft()
        draft.observe(level: 0.4, at: 1)
        draft.replace(with: "先说第一句")
        draft.replace(with: "再说第二句", receivedAt: 3)
        #expect(draft.bubbles == ["先说第一句", "再说第二句"])
    }

    @Test func decoderLatencyAfterEnterDoesNotSplitAFinalCorrection() {
        var draft = VoiceDraft()
        draft.observe(level: 0.4, at: 1)
        draft.replace(with: "书里有一行")
        draft.markInputEnded(at: 1.2)
        draft.replace(with: "书里有一行字。", final: true, receivedAt: 4)
        #expect(draft.bubbles == ["书里有一行字。"])
    }

    @Test func timingPreservesAnIdenticalPhraseAcrossSeveralRecognitionWindows() {
        var draft = VoiceDraft()
        for start in [0.1, 2.0, 4.0] {
            draft.replace(with: "收到。", segments: [.init(offset: 0, start: start, duration: 0.3)])
        }
        draft.replace(with: "收到！", segments: [.init(offset: 0, start: 4.0, duration: 0.4)], final: true)
        #expect(draft.bubbles == ["收到。", "收到。", "收到！"])
        #expect(draft.transcript == "收到。 收到。 收到！")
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
