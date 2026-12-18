import Foundation
import Testing
import ChatCore
@testable import BubbleChat
@testable import MonitoringFeature

@MainActor struct DiskWorkflowTests {
    private static let analysis = #"{"summary":"两份文件，分别判断","groups":[{"title":"缓存","reason":"可重新生成","recommendation":"clean","files":[2]},{"title":"下载","reason":"可能是唯一副本","recommendation":"keep","files":[1]}]}"#
    private static let cleanSecond = #"{"reply":"只清缓存","delete":[2]}"#
    private static let keepAll = #"{"reply":"全部保留","delete":[]}"#

    private final class Model: BackgroundEngine {
        struct Request { let prompt: String; let reply: (String?) -> Void }
        private(set) var requests: [Request] = []
        func request(prompt: String, trace: @escaping (String) -> Void, notifyOnCancel: Bool,
                     completion: @escaping (String?) -> Void) -> Bool {
            requests.append(.init(prompt: prompt, reply: completion)); return true
        }
        // Tests deliberately retain callbacks so they can arrive after cancellation.
        func cancel() {}
    }

    @MainActor private struct Fixture {
        let monitor: MonitorCoordinator, model: Model, home: URL
        var disk: DiskSpaceMonitor { monitor.disk }
        var download: URL { home.appendingPathComponent("Downloads/original.dat") }
        var cache: URL { home.appendingPathComponent("Library/Caches/sample.bin") }
        var bothIntact: Bool { [download, cache].allSatisfy { FileManager.default.fileExists(atPath: $0.path) } }
        func request(_ n: Int) async throws -> Model.Request {
            try await DiskWorkflowTests.until { model.requests.count >= n }
            return model.requests[n - 1]
        }
        func finishAnalysis() async throws -> UUID {
            let first = try await request(1)
            first.reply(DiskWorkflowTests.analysis)
            try await DiskWorkflowTests.until { disk.analysis != nil && !disk.busy }
            return try #require(disk.report?.id)
        }
    }

    private static func until(_ predicate: () -> Bool) async throws {
        let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(3))
        while !predicate() && clock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(predicate(), "Monitor did not reach the expected state")
    }
    private func withFixture(available: Int64 = 19_999_999_999, enabled: Bool = true,
                             seed: Bool = true, _ run: (Fixture) async throws -> Void) async throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let home = root.appendingPathComponent("home"), config = root.appendingPathComponent("config")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        _ = try Configuration.prepare(at: config)
        let model = Model()
        let route = AgentRegistration(id: "disk-fixture", name: "Disk fixture", make: { _, _ in
            Issue.record("Disk review must not open a foreground adapter"); throw CocoaError(.featureUnsupported)
        }, background: { _, _, _ in model })
        let chat = ChatSession(root: config, environment: ["HOME": home.path], registry: .init(backends: [route], defaultID: route.id))
        let service = DiskCleanupService(home: home, entryLimit: 100, resultLimit: 40, capacityReading: { _ in available })
        let monitor = MonitorCoordinator(chat: chat, log: DiagnosticLog(root: config), diskService: service,
            diskAlert: { _ in }, show: { _, _, _ in Issue.record("Disk analysis entered the chat delivery path") })
        let f = Fixture(monitor: monitor, model: model, home: home)
        if seed {
            for (url, count) in [(f.download, 65_536), (f.cache, 8_192)] {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                var data = Data("fixture-body-not-for-the-model".utf8); data.append(Data(repeating: 65, count: count))
                try data.write(to: url)
            }
        }
        monitor.options.diskSettings.enabled = enabled; monitor.start()
        defer { monitor.stop(); chat.close {} }
        try await run(f)
    }

    @Test func lowSpaceUsesMockTwiceAndOnlyConfirmedFileIsRemoved() async throws {
        try await withFixture { f in
            let report = try await f.finishAnalysis()
            let prompt = f.model.requests[0].prompt
            #expect(prompt.contains("19999999999") && prompt.contains("sample.bin") && prompt.contains("original.dat"))
            #expect(!prompt.contains(f.home.path) && !prompt.contains("fixture-body-not-for-the-model"))
            #expect(f.disk.decision == nil && f.bothIntact)
            f.disk.confirm(reportID: report)
            #expect(f.disk.report?.id == report && !f.disk.busy)
            f.disk.instruction = "只清第一组，下载保留"; f.disk.prepareDecision()
            let request = try await f.request(2)
            #expect(request.prompt.contains("只清第一组，下载保留"))
            request.reply(Self.cleanSecond)
            try await Self.until { f.disk.decision != nil }
            #expect(f.disk.decision?.delete == [2] && f.bothIntact)
            f.disk.confirm(reportID: UUID())
            #expect(!f.disk.busy && f.bothIntact && f.disk.report?.id == report)
            f.disk.confirm(reportID: report); f.disk.confirm(reportID: report)
            try await Self.until { !f.disk.busy }
            #expect(FileManager.default.fileExists(atPath: f.download.path))
            #expect(!FileManager.default.fileExists(atPath: f.cache.path))
            #expect(f.disk.report == nil && f.disk.decision == nil && f.model.requests.count == 2)
        }
    }

    @Test func editInvalidatesDraftAndKeepAllNeverDeletes() async throws {
        try await withFixture { f in
            let report = try await f.finishAnalysis()
            f.disk.instruction = "只删缓存"; f.disk.prepareDecision(); try await f.request(2).reply(Self.cleanSecond)
            try await Self.until { f.disk.decision != nil }
            f.disk.instruction = "改为全部保留"; f.disk.confirm(reportID: report)
            #expect(f.disk.decision == nil && !f.disk.busy && f.bothIntact)
            f.disk.prepareDecision(); try await f.request(3).reply(Self.keepAll)
            try await Self.until { !f.disk.busy }
            #expect(f.disk.decision?.delete == [])
            f.disk.confirm(reportID: report)
            #expect(f.disk.report?.id == report && !f.disk.busy && f.bothIntact)
        }
    }

    @Test(arguments: ["not JSON", #"{"reply":"越界","delete":[3]}"#, #"{"reply":"重复","delete":[1,1]}"#])
    func invalidDecisionLeavesNoExecutableDraft(_ invalid: String) async throws {
        try await withFixture { f in
            let report = try await f.finishAnalysis()
            f.disk.instruction = "只清缓存"; f.disk.prepareDecision(); try await f.request(2).reply(invalid)
            try await Self.until { !f.disk.busy }; f.disk.confirm(reportID: report)
            #expect(f.disk.decision == nil && f.disk.report?.id == report && !f.disk.busy && f.bothIntact)
        }
    }

    @Test func failedAnalysisCanRetryAndLateCancelledDecisionCannotRevive() async throws {
        try await withFixture { f in
            let first = try await f.request(1); first.reply(nil)
            try await Self.until { !f.disk.busy }
            #expect(f.disk.analysis == nil && f.disk.decision == nil && f.bothIntact)
            f.disk.analyze(); let retry = try await f.request(2); retry.reply(Self.analysis)
            try await Self.until { f.disk.analysis != nil }
            let oldReport = try #require(f.disk.report?.id)
            f.disk.instruction = "清第一组"; f.disk.prepareDecision(); let late = try await f.request(3)
            f.monitor.options.diskSettings.enabled = false
            f.monitor.options.diskSettings.enabled = true
            let fresh = try await f.request(4); late.reply(Self.cleanSecond); fresh.reply(Self.analysis)
            try await Self.until { !f.disk.busy && f.disk.analysis != nil }
            #expect(f.disk.report?.id != oldReport && f.disk.decision == nil && f.bothIntact)
            f.disk.confirm(reportID: oldReport)
            #expect(!f.disk.busy && f.bothIntact)
        }
    }

    @Test func disabledOrExactlyAtThresholdDoesNotAnalyzeUntilRequested() async throws {
        try await withFixture(available: 20_000_000_000, enabled: false) { f in
            f.disk.analyze(); #expect(!f.disk.busy && f.model.requests.isEmpty)
            f.monitor.options.diskSettings.enabled = true
            try await Self.until { f.disk.capacity == "可用空间：" + DiskSpaceMonitor.size(20_000_000_000) }
            #expect(!f.disk.busy && f.model.requests.isEmpty)
            f.disk.analyze(); _ = try await f.finishAnalysis()
            #expect(f.model.requests.count == 1 && f.bothIntact)
        }
    }

    @Test func emptyInventoryDoesNotCallModel() async throws {
        try await withFixture(seed: false) { f in
            try await Self.until { f.disk.report != nil && !f.disk.busy }
            #expect(f.disk.report?.files.isEmpty == true && f.model.requests.isEmpty && f.disk.analysis == nil)
        }
    }
}
