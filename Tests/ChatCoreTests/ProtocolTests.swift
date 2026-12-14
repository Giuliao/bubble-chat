import Foundation
import Testing
@testable import ChatCore

struct ProtocolTests {
    @Test func fragmentedUnicodeAndCRLF() throws {
        let one = "{\"text\":\"气泡🫧\u{2028}聊天\"}", two = "{\"type\":\"agent_settled\"}"
        var parser = LineFramer(), lines = [String]()
        for byte in (one + "\r\n" + two + "\n").utf8 {
            try parser.feed(Data([byte])) { lines.append(String(decoding: $0, as: UTF8.self)) }
        }
        #expect(lines == [one, two]); #expect(parser.partial.isEmpty)
    }
    @Test func deltaAndSettledNotEarlyAgentEnd() throws {
        guard case let .delta(1, value) = try WireEvent.decode(Data(#"{"type":"message_update","assistantMessageEvent":{"type":"text_delta","contentIndex":1,"delta":"你好"}}"#.utf8)) else { Issue.record("missing delta"); return }
        #expect(value == "你好")
        guard case .ignored = try WireEvent.decode(Data(#"{"type":"agent_end"}"#.utf8)), case .settled(true) = try WireEvent.decode(Data(#"{"type":"agent_settled","aborted":true}"#.utf8)) else { Issue.record("incorrect lifecycle"); return }
    }
    @Test func configIsolationAndInvalidCustomPath() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var c = try Configuration.prepare(at: root); c.piPath = "/bin/sh"
        let proc = try c.launch(root: root, environment: [:])
        #expect(proc.environment?["PI_CODING_AGENT_DIR"] == nil)
        #expect(!proc.arguments!.contains("--model"))
        let custom = root.appendingPathComponent("cli-profile").path
        let inherited = try c.launch(root: root, environment: ["PI_CODING_AGENT_DIR": custom, "PI_CODING_AGENT_SESSION_DIR": "/other/sessions"])
        #expect(inherited.environment?["PI_CODING_AGENT_DIR"] == custom)
        #expect(inherited.environment?["PI_CODING_AGENT_SESSION_DIR"] == root.appendingPathComponent("sessions").path)
        #expect(inherited.arguments!.contains("--no-extensions"))
        c.piAgentDir = root.path; c.model = "other/model"; c.loadPiExtensions = true
        let explicit = try c.launch(root: root, environment: ["PI_CODING_AGENT_DIR": custom])
        #expect(explicit.environment?["PI_CODING_AGENT_DIR"] == root.path)
        #expect(explicit.arguments!.suffix(2) == ["--model", "other/model"])
        #expect(!explicit.arguments!.contains("--no-extensions")); #expect(explicit.arguments!.contains("--no-tools"))
        #expect(proc.environment?["PI_CODING_AGENT_SESSION_DIR"] == root.appendingPathComponent("sessions").path)
        #expect(proc.arguments!.contains("--continue")); #expect(proc.arguments!.contains("--no-tools")); #expect(!proc.arguments!.contains("--no-session"))
        c.piPath = "/missing/pi"; #expect(throws: (any Error).self) { try c.launch(root: root) }
        try Data("not json".utf8).write(to: root.appendingPathComponent("app.json")); #expect(throws: (any Error).self) { try Configuration.prepare(at: root) }
    }
    @Test func foregroundPiPermissionsNeverExpandBackgroundTools() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var c = try Configuration.prepare(at: root); c.piPath = "/bin/sh"
        let target = try SessionArchive(root: root).makeEmpty()
        let regular = try c.launch(root: root, environment: [:], sessionFile: target, bridgeToken: "fixture")
        #expect(regular.environment?["BUBBLE_PI_APPROVE_TOOLS"] == "1")
        #expect(regular.arguments?.contains("--no-tools") == false)
        #expect(regular.arguments?.contains("builtin:mcp") == true)
        c.piPermission = .fullAccess; try c.saveConnection(at: root)
        let restored = try Configuration.prepare(at: root)
        #expect(restored.piPermission == .fullAccess && restored.codexPermission == nil)
        let full = try restored.launch(root: root, environment: ["BUBBLE_PI_APPROVE_TOOLS": "1"], sessionFile: target, bridgeToken: "fixture")
        #expect(full.environment?["BUBBLE_PI_APPROVE_TOOLS"] == nil)
        #expect(full.arguments?.contains("--no-tools") == false)
        let background = try restored.launch(root: root, environment: [:], isolatedAdvice: true)
        #expect(background.arguments?.contains("--no-tools") == true)
        #expect(background.arguments?.contains("builtin:mcp") == false)
        #expect(background.arguments?.contains("--no-extensions") == true)
    }

    @Test func authoritativeFinalSkipsInternalBlocks() throws {
        let data = Data(#"{"type":"message_end","message":{"role":"assistant","stopReason":"stop","content":[{"type":"thinking","thinking":"private"},{"type":"text","text":"最终"}]}}"#.utf8)
        guard case let .final(text, reason, _, _) = try WireEvent.decode(data) else { Issue.record("missing final"); return }
        #expect(text == "最终"); #expect(reason == "stop")
    }
}

