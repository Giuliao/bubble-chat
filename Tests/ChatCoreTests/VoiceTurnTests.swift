import VoiceFeature
import Testing
import ChatCore

struct VoiceTurnTests {
    @Test func firstPressStartsAndSecondPressStopsWithoutSending() {
        var turn = VoiceTurn()
        let start = turn.toggleRecording()
        #expect(start == .start && turn.phase == .recording && turn.confirmedCandidate == nil)
        let stop = turn.toggleRecording()
        #expect(stop == .finish && turn.phase == .processing && turn.confirmedCandidate == nil)
        let third = turn.toggleRecording()
        #expect(third == .ignored && turn.phase == .processing)
        let draft = turn.complete("  测试转写 \n\t 保留这句话  ")
        #expect(draft == .ready("测试转写 保留这句话"))
        #expect(turn.confirmedCandidate == "测试转写 保留这句话")
        turn.discard()
        #expect(turn.confirmedCandidate == nil && turn.phase == .idle)
    }

    @Test func oneEnterDuringRecordingSendsFinalExactlyOnce() {
        var turn = VoiceTurn()
        _ = turn.toggleRecording()
        let stopsRecording = turn.requestSend()
        #expect(stopsRecording && turn.phase == .processing && turn.sendRequested)
        let beforeFinal = turn.takeSendCandidate()
        let secondEnter = turn.requestSend()
        #expect(beforeFinal == nil && !secondEnter)
        let result = turn.complete("好，发这段。")
        #expect(result == .ready("好，发这段。"))
        let first = turn.takeSendCandidate(), duplicate = turn.takeSendCandidate()
        #expect(first == "好，发这段。" && duplicate == nil && turn.phase == .idle)
    }

    @Test func escapeWhileFinalizingDisarmsPendingSend() {
        var turn = VoiceTurn()
        _ = turn.toggleRecording(); _ = turn.requestSend()
        turn.discard()
        let late = turn.complete("旧转写")
        let candidate = turn.takeSendCandidate()
        #expect(late == .ignored && candidate == nil && !turn.sendRequested)
    }

    @Test func stopAloneDoesNotSubmitAndEnterSendsThePreview() {
        var turn = VoiceTurn()
        _ = turn.toggleRecording(); _ = turn.toggleRecording(); _ = turn.complete("只停录")
        let beforeEnter = turn.takeSendCandidate()
        #expect(beforeEnter == nil && !turn.sendRequested)
        let startsFinalizing = turn.requestSend()
        let afterEnter = turn.takeSendCandidate()
        #expect(!startsFinalizing && afterEnter == "只停录")
    }

    @Test func recordingLimitStopsOnceAndPreviewCanBeReplaced() {
        var turn = VoiceTurn()
        _ = turn.toggleRecording()
        let stopped = turn.finishRecording(), repeated = turn.finishRecording()
        #expect(stopped && !repeated)
        let result = turn.complete("识别完成")
        #expect(result == .ready("识别完成"))
        let restart = turn.toggleRecording()
        #expect(restart == .start && turn.confirmedCandidate == nil)
    }

    @Test func discardIgnoresLateCallbacksAndRejectsIncompleteDrafts() {
        var turn = VoiceTurn()
        _ = turn.toggleRecording()
        turn.discard()
        let late = turn.complete("取消后返回的结果")
        #expect(late == .ignored && turn.confirmedCandidate == nil)
        _ = turn.toggleRecording(); _ = turn.toggleRecording()
        let empty = turn.complete(" \n ")
        #expect(empty == .empty && turn.confirmedCandidate == nil)
        _ = turn.toggleRecording(); _ = turn.toggleRecording()
        let tooLong = turn.complete(String(repeating: "字", count: VoiceTurn.maxCharacters + 1))
        #expect(tooLong == .tooLong && turn.confirmedCandidate == nil)
    }
}
