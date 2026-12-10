import Testing
import ChatCore

struct VoiceTurnTests {
    @Test func tapAndRepeatedKeyDownCannotStartAnotherRecording() {
        var turn = VoiceTurn()
        let first = turn.pressRecord(), repeated = turn.pressRecord(), released = turn.releaseRecord(), started = turn.startRecording()
        #expect(first && !repeated && !released && !started)
        #expect(turn.phase == .idle)
    }

    @Test func releaseOnlyStopsRecordingAndDraftNeedsSeparateConfirmation() {
        var turn = VoiceTurn()
        let armed = turn.pressRecord(), started = turn.startRecording()
        #expect(armed && started && turn.confirmedCandidate == nil)
        let released = turn.releaseRecord()
        #expect(released && turn.phase == .processing && turn.confirmedCandidate == nil)
        let reply = turn.complete("  测试转写 \n\t 保留这句话  ")
        #expect(reply == .ready("测试转写 保留这句话"))
        #expect(turn.confirmedCandidate == "测试转写 保留这句话")
        turn.discard()
        #expect(turn.confirmedCandidate == nil && turn.phase == .idle)
    }

    @Test func recordingLimitStopsOnceAndRequiresKeyReleaseBeforeSending() {
        var turn = VoiceTurn()
        let armed = turn.pressRecord(), started = turn.startRecording(), stopped = turn.finishRecording(), repeated = turn.finishRecording()
        #expect(armed && started && stopped && !repeated)
        let reply = turn.complete("识别完成")
        #expect(reply == .ready("识别完成") && turn.confirmedCandidate == nil)
        let released = turn.releaseRecord()
        #expect(!released && turn.confirmedCandidate == "识别完成")
    }

    @Test func discardIgnoresLateCallbacksAndRejectsIncompleteDrafts() {
        var turn = VoiceTurn()
        _ = turn.pressRecord(); _ = turn.startRecording()
        turn.reset()
        let late = turn.complete("取消后返回的结果")
        #expect(late == .ignored && turn.confirmedCandidate == nil)
        _ = turn.pressRecord(); _ = turn.startRecording(); _ = turn.releaseRecord()
        let empty = turn.complete(" \n ")
        #expect(empty == .empty && turn.confirmedCandidate == nil)
        _ = turn.pressRecord(); _ = turn.startRecording(); _ = turn.releaseRecord()
        let tooLong = turn.complete(String(repeating: "字", count: VoiceTurn.maxCharacters + 1))
        #expect(tooLong == .tooLong && turn.confirmedCandidate == nil)
    }
}
