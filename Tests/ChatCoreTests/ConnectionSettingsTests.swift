import Foundation
import Testing
import ChatCore

struct ConnectionSettingsTests {
    @Test func editsPreserveUnknownValuesAndSharedDefaults() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var config = try Configuration.prepare(at: root); let file = root.appendingPathComponent("app.json")
        try Data(#"{"piPath":null,"extra":{"keep":42},"model":"old"}"#.utf8).write(to: file)
        config.model = " provider/model "; config.piAgentDir = "  "; config.loadPiExtensions = true
        try config.saveConnection(at: root)
        let value = try Configuration.prepare(at: root)
        #expect(value.model == "provider/model" && value.piPath == nil && value.piAgentDir == nil && value.loadPiExtensions == true)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        #expect((json?["extra"] as? [String: Int])?["keep"] == 42)
        config.model = ""; try config.saveConnection(at: root)
        #expect(try Configuration.prepare(at: root).model == nil)
        let invalid = Data("bad JSON".utf8); try invalid.write(to: file)
        #expect(throws: (any Error).self) { try config.saveConnection(at: root) }
        #expect(try Data(contentsOf: file) == invalid)
    }
}
