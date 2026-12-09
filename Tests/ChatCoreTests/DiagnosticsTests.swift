import Foundation
import Testing
@testable import ChatCore

struct DiagnosticsTests {
    @Test func rotatesAndKeepsLatestEntries() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = DiagnosticLog(root: root, limit: 512)
        for n in 0..<30 { log.note("test phase=scheduled sequence=\(n)") }
        let lines = log.tail(lines: 2).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines.first?.hasSuffix("sequence=28") == true)
        #expect(lines.last?.hasSuffix("sequence=29") == true)
        for filename in ["diagnostics.log", "diagnostics.previous.log"] {
            let file = root.appendingPathComponent(filename)
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            let size = try #require((attributes[.size] as? NSNumber)?.intValue)
            #expect((1...512).contains(size))
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        }
    }

    @Test func separatesLocalSilenceFromModelSilence() {
        let options = CompanionOptions()
        var gate = CompanionGate()
        #expect(gate.decision(now: 0, options: options, roll: 0.99, jitter: 0) == .sampledOut)
        #expect(gate.decision(now: 0, options: options, roll: 0.01, jitter: 0) == .scheduled(12))
        gate.record(at: 0)
        #expect(gate.decision(now: 10, options: options, roll: 0.01, jitter: 0) == .cooldown)
        #expect(CompanionSpeech.classify("随口聊： SKIP") == .skip)
        #expect(CompanionSpeech.classify("Pi:") == .empty)
        #expect(CompanionSpeech.classify("随口说一句。") == .line("随口说一句。"))
    }

    @Test func modelErrorIsReducedToCategory() {
        #expect(MonitorAdvisor.modelStatus(reason: "error", error: "service unavailable (503): private details") == "provider_http_503")
        #expect(MonitorAdvisor.modelStatus(reason: "error", error: "missing API key: private details") == "provider_auth")
        #expect(MonitorAdvisor.modelStatus(reason: "error", error: "private details") == "model_failed")
    }
}
