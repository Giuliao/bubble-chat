import Foundation
import Testing
import ChatCore
@testable import MonitoringFeature
@testable import BubbleChat

@MainActor struct MonitorDeliveryTests {
    private struct Delivery: Equatable {
        let context: String, trace: String, local: String?
    }

    // Use the production coordinator, agent routing and completion handling. Only the
    // model engine and the final delivery sink are replaced; no CLI, timers or UI.
    private final class Model: BackgroundEngine {
        var accepts = true
        var prompts: [String] = []
        var reply: ((String?) -> Void)?
        func request(prompt: String, trace: @escaping (String) -> Void, notifyOnCancel: Bool,
                     completion: @escaping (String?) -> Void) -> Bool {
            prompts.append(prompt)
            if accepts { reply = completion }
            return accepts
        }
        // Retain the callback to simulate transports that reply even after cancellation.
        func cancel() {}
    }

    private func withMonitor(_ test: (MonitorCoordinator, Model, @escaping () -> [Delivery]) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        _ = try Configuration.prepare(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = Model()
        let route = AgentRegistration(id: "fixture", name: "Fixture", make: { _, _ in
            Issue.record("A monitor must not open the foreground adapter")
            throw CocoaError(.featureUnsupported)
        }, background: { _, _, _ in model })
        let chat = ChatSession(root: root, environment: ["HOME": root.path], registry: .init(backends: [route], defaultID: route.id))
        var delivered: [Delivery] = []
        let monitor = MonitorCoordinator(chat: chat, log: DiagnosticLog(root: root)) { context, trace, local in
            delivered.append(.init(context: context, trace: trace, local: local))
        }
        defer { monitor.stop(); chat.close {} }
        monitor.options.piAdviceEnabled = true
        try test(monitor, model, { delivered })
    }

    private var cpu: MonitorAlert {
        .cpu(latest: 95, peak: 97, duration: 10, top: [.init(name: "Fixture Editor", kind: .app, value: 173)])
    }
    private func memory() throws -> MonitorAlert {
        let reading = try #require(MemoryReading(usedBytes: 94, totalBytes: 100))
        return .memory(reading, top: [.init(name: "Fixture Browser", kind: .app, value: 42)])
    }

    @Test(arguments: [true, false], [true, false])
    func replyIsDeliveredAfterLocalRanking(forCPU: Bool, shareNames: Bool) throws {
        try withMonitor { monitor, model, deliveries in
            // Give the other resource the opposite permission to catch crossed switches.
            monitor.options.shareCPUAppNames = forCPU ? shareNames : !shareNames
            monitor.options.memorySettings.shareAppNames = forCPU ? !shareNames : shareNames
            let alert = try forCPU ? cpu : memory()
            let name = forCPU ? "Fixture Editor" : "Fixture Browser"
            monitor.emit(alert)
            let local = try #require(deliveries().only)
            #expect(local.local?.contains(name) == true && local.context.contains(name) == shareNames)
            #expect(!local.context.contains("Agent 建议："))
            let prompt = try #require(model.prompts.only)
            #expect(prompt.contains(name) == shareNames)
            let jsonLine = try #require(prompt.split(separator: "\n").last)
            let payload = try #require(try JSONSerialization.jsonObject(with: Data(jsonLine.utf8)) as? [String: Any])
            let rows = try #require(payload[forCPU ? "top_cpu" : "top_memory"] as? [[String: Any]])
            let row = try #require(rows.only)
            #expect(row["rank"] as? Int == 1 && row[forCPU ? "percent_of_one_logical_core" : "footprint_bytes"] as? Int == (forCPU ? 173 : 42))
            let finish = try #require(model.reply)
            finish("  先保存当前工作，再复查占用。  ")
            let messages = deliveries()
            try #require(messages.count == 2)
            #expect(messages[0] == local && messages[1].trace != local.trace)
            #expect(messages[1].context.contains("Agent 建议：先保存当前工作，再复查占用。"))
            #expect(messages[1].context.contains(name) == shareNames)
            #expect(messages[1].local?.contains(name) == true && messages[1].local?.contains("先保存当前工作") == true)
            #expect(messages[1].local?.contains(forCPU ? "173%" : "42") == true)
            finish("重复回调")
            #expect(deliveries() == messages && model.prompts.count == 1)
        }
    }

    enum Failure: CaseIterable { case rejected, noOutput, blank, stopped }
    @Test(arguments: Failure.allCases) func failedOrCancelledAdviceLeavesOriginalAlert(_ failure: Failure) throws {
        try withMonitor { monitor, model, deliveries in
            model.accepts = failure != .rejected
            monitor.emit(try memory())
            let original = try #require(deliveries().only)
            #expect(original.local?.contains("Fixture Browser") == true && !original.context.contains("Fixture Browser"))
            if failure == .rejected {
                #expect(model.reply == nil)
            } else {
                let finish = try #require(model.reply)
                if failure == .stopped { monitor.stop() }
                finish(failure == .stopped ? "迟到的建议" : failure == .blank ? " \n " : nil)
            }
            #expect(model.prompts.count == 1 && deliveries() == [original])
        }
    }

    @Test func adviceOffNeverRequestsOrSharesEvenWithSavedNameConsent() throws {
        try withMonitor { monitor, model, deliveries in
            monitor.options.shareCPUAppNames = true; monitor.options.memorySettings.shareAppNames = true
            monitor.options.piAdviceEnabled = false
            monitor.emit(cpu); monitor.emit(try memory())
            #expect(model.prompts.isEmpty)
            let messages = deliveries()
            try #require(messages.count == 2)
            for (message, name) in zip(messages, ["Fixture Editor", "Fixture Browser"]) {
                #expect(message.local?.contains(name) == true && !message.context.contains(name))
            }
        }
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
