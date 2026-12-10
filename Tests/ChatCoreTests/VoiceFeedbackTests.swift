import VoiceFeature
import CoreGraphics
import Foundation
import Testing
import ChatCore

struct VoiceFeedbackTests {
    @Test func quietInputDoesNotEmitBubblesAndLouderInputEmitsMoreOften() {
        #expect(VoiceFeedback.normalizedLevel(rms: 0) == 0)
        #expect(VoiceFeedback.normalizedLevel(rms: .nan) == 0)
        #expect(VoiceFeedback.normalizedLevel(rms: 0.01) < VoiceFeedback.normalizedLevel(rms: 0.20))
        func births(_ level: Double) -> Int {
            var feedback = VoiceFeedback(), seen = Set<Double>()
            for tick in 0..<75 {
                feedback.update(level: level, at: Double(tick) / 25)
                seen.formUnion(feedback.particles.map(\.born))
            }
            return seen.count
        }
        #expect(births(0) == 0)
        #expect(births(0.3) > 0)
        #expect(births(0.9) > births(0.3))
        var feedback = VoiceFeedback()
        feedback.update(level: 1, at: 0)
        #expect(!feedback.particles.isEmpty)
        for tick in 1...60 { feedback.update(level: 0, at: Double(tick) / 25) }
        #expect(feedback.particles.isEmpty)
    }

    @Test func recordingCapsuleIsCenteredAboveBottomDock() {
        let screen = CGRect(x: -1440, y: -100, width: 1440, height: 900)
        let size = VoiceFeedback.capsuleSize
        #expect(size.width == 88 && size.height == 26)
        let bottomDock = CGRect(x: -1440, y: -45, width: 1440, height: 820)
        let bottom = VoiceFeedback.dockFrame(content: size, screen: screen, usable: bottomDock)
        #expect(bottom.midX == screen.midX && bottom.minY == bottomDock.minY + 12)
        let hiddenDock = CGRect(x: -1440, y: -100, width: 1440, height: 875)
        let hidden = VoiceFeedback.dockFrame(content: size, screen: screen, usable: hiddenDock)
        #expect(hidden.midX == screen.midX && hidden.minY > screen.minY)
    }

    @Test func systemDictationErrorIsIdentifiedEvenWhenWrapped() {
        let disabled = NSError(domain: "kLSRErrorDomain", code: 201)
        let wrapped = NSError(domain: "kAFAssistantErrorDomain", code: 1101, userInfo: [NSUnderlyingErrorKey: disabled])
        #expect(LocalSpeechIssue(error: wrapped) == .dictationDisabled)
        #expect(LocalSpeechIssue(error: NSError(domain: "other", code: 201)) == .recognition)
    }

    @Test func onlyUndecidedPermissionsCanBeRequested() {
        #expect(VoicePermission.pending.canRequest)
        #expect(!VoicePermission.allowed.canRequest)
        #expect(!VoicePermission.denied.canRequest)
        #expect(!VoicePermission.restricted.canRequest)
    }
}
