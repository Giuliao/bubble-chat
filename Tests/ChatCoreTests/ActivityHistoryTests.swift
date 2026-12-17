import Foundation
import Testing
import ChatCore

struct ActivityHistoryTests {
    @MainActor @Test func historySurvivesReloadAndDoesNotEnterChat() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let h = ActivityHistory(root: root)
        #expect(h.problem == nil && h.messages.isEmpty)
        h.record(" \n  ", source: .conversation)
        h.record(" 随口说句测试话。 ", source: .conversation, at: Date(timeIntervalSince1970: 10))
        h.record("CPU 测试提示", source: .monitor, at: Date(timeIntervalSince1970: 20))
        h.record("发送失败测试提示", source: .sendFailure, at: Date(timeIntervalSince1970: 30))
        let reloaded = ActivityHistory(root: root)
        #expect(reloaded.messages == h.messages)
        #expect(reloaded.messages.map(\.text) == ["随口说句测试话。", "CPU 测试提示", "发送失败测试提示"])
        #expect(reloaded.messages.map(\.source) == [.conversation, .monitor, .sendFailure])
        #expect(reloaded.messages.last?.sessionName == nil)
        #expect(ChatSession(root: root).lines.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("sessions").path))
    }

    @MainActor @Test func legacyHistoryRemainsUnlinkedAndNewMessagesKeepTheirSession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("activity-history.json")
        let legacy = #"[{"id":"31008057-75BA-4D53-AC24-B6BA77F3B174","date":0,"source":"conversation","text":"旧推送"}]"#
        try Data(legacy.utf8).write(to: file)
        let history = ActivityHistory(root: root), id = UUID()
        #expect(history.messages.first?.sessionName == nil)
        #expect(try Data(contentsOf: file) == Data(legacy.utf8))
        history.record("新推送", source: .monitor, id: id, sessionName: "saved.jsonl")
        let restored = ActivityHistory(root: root).messages
        #expect(restored.count == 2 && restored.first?.sessionName == nil)
        #expect(restored.last?.id == id && restored.last?.sessionName == "saved.jsonl")
    }

    @MainActor @Test func corruptHistoryRemainsIntact() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("activity-history.json")
        let damaged = Data("not json".utf8); try damaged.write(to: file)
        let h = ActivityHistory(root: root)
        h.record("内存记录", source: .conversation)
        #expect(h.messages.map(\.text) == ["内存记录"] && h.problem != nil)
        #expect(try Data(contentsOf: file) == damaged)
        for index in 0..<ActivityHistory.capacity { h.record("测试 \(index)", source: .monitor) }
        #expect(h.messages.count == ActivityHistory.capacity)
        #expect(h.messages.first?.text == "测试 0")
    }
}
