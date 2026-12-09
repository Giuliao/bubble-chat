import Foundation
import Testing
import ChatCore

struct CompanionTests {
    @Test func defaultsAndProbability() {
        var options = CompanionOptions(); let gate = CompanionGate()
        #expect(!options.enabled && options.usePi)
        #expect(gate.proposal(now: 0, options: options, roll: 0, jitter: 0) == nil)
        options.enabled = true
        #expect(gate.proposal(now: 0, options: options, roll: 0.35, jitter: 1) == nil)
        #expect(gate.proposal(now: 0, options: options, roll: 0, jitter: 0) == 12)
        #expect(gate.proposal(now: 0, options: options, roll: 0, jitter: 1) == 60)
        options.randomness = 0
        #expect(gate.proposal(now: 0, options: options, roll: 0, jitter: 1) == nil)
    }
    @Test func keepsQuietBetweenComments() {
        var options = CompanionOptions(); options.enabled = true; options.quietMinutes = 5
        var gate = CompanionGate(); gate.record(at: 100)
        #expect(gate.proposal(now: 399, options: options, roll: 0, jitter: 0.5) == nil)
        #expect(gate.proposal(now: 400, options: options, roll: 0, jitter: 0.5) == 36)
    }
    @Test func mapsOnlyAllowlistedAppsAndVariesVoice() {
        #expect(CompanionContext(bundleID: "com.apple.Safari") == .browser)
        #expect(CompanionContext(bundleID: "com.apple.MobileSMS") == nil)
        #expect(CompanionContext(bundleID: "com.example.passwordmanager") == nil)
        let prompt = CompanionSpeech.contextPrompt(.browser, humor: 3)
        #expect(prompt.contains("浏览器") && prompt.contains("3/4") && !prompt.contains("Safari"))
        #expect(CompanionSpeech.local(.coding, humor: 0, variant: 0) != CompanionSpeech.local(.coding, humor: 4, variant: 0))
        #expect(CompanionSpeech.local(.coding, humor: 4, variant: 0) != CompanionSpeech.local(.coding, humor: 4, variant: 1))
    }
    @Test func inheritsPiDefaultButPreservesExplicitOptOut() throws {
        let missing = try JSONDecoder().decode(CompanionOptions.self, from: Data(#"{"enabled":true}"#.utf8))
        #expect(missing.enabled && missing.usePi)
        let local = try JSONDecoder().decode(CompanionOptions.self, from: Data(#"{"enabled":true,"usePi":false,"humor":4}"#.utf8))
        #expect(local.enabled && !local.usePi && local.humor == 4)
    }
    @Test func preferencesRoundTrip() throws {
        var options = CompanionOptions(); options.enabled = true; options.usePi = true; options.humor = 3; options.randomness = 0.7
        let decoded = try JSONDecoder().decode(CompanionOptions.self, from: JSONEncoder().encode(options))
        #expect(decoded == options)
    }
}
