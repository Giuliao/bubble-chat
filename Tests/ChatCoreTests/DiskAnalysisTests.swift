import Foundation
import Testing
@testable import MonitoringFeature

struct DiskAnalysisTests {
    @Test func dynamicGroupsAndUserDecisionNeverExecuteByThemselves() async throws {
        let fm = FileManager.default, home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let dir = home.appendingPathComponent("Downloads")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in ["a.custom", "b.custom"] {
            try Data(repeating: 0x42, count: 8192).write(to: dir.appendingPathComponent(name))
        }
        let service = DiskCleanupService(home: home), report = try await service.analyze()
        try #require(report.files.count == 2)
        let prompt = DiskAnalysis.prompt(for: report, available: 100, thresholdGB: 20)
        #expect(prompt.contains("a.custom") && !prompt.contains(home.path))
        let model = #"{"summary":"两份不同用途的下载","groups":[{"title":"历史下载","reason":"先确认是否有备份","recommendation":"review","files":[2]},{"title":"待核实","reason":"不确定用途","recommendation":"keep","files":[1]}]}"#
        let analysis = try DiskAnalysis.parse(model, for: report)
        #expect(analysis.groups[0].files == [2])
        #expect(analysis.decisionPrompt(for: report, instruction: "只清第一组").contains("只清第一组"))
        let keep = try DiskAnalysis.parseDecision(#"{"reply":"全部保留","delete":[]}"#, for: report)
        #expect(keep.delete.isEmpty)
        for invalid in [#"{"reply":"无效","delete":[3]}"#, #"{"reply":"重复","delete":[1,1]}"#, #"{"reply":"路径","delete":["some/file"]}"#, "删除文件"] {
            #expect(throws: (any Error).self) { try DiskAnalysis.parseDecision(invalid, for: report) }
        }
        #expect(throws: (any Error).self) { try DiskAnalysis.parse(model.replacingOccurrences(of: "[2]", with: "[1]"), for: report) }
        #expect(throws: (any Error).self) { try DiskAnalysis.parse(model.replacingOccurrences(of: "[2]", with: "[0]"), for: report) }
        let plan = try DiskAnalysis.parseDecision(#"{"reply":"仅第一组","delete":[2]}"#, for: report)
        #expect(try fm.contentsOfDirectory(atPath: dir.path).count == 2)
        let result = await service.cleanConfirmed(report, selected: Set(plan.delete.map { report.files[$0 - 1].id }))
        #expect(result.removed == 1 && fm.fileExists(atPath: home.appendingPathComponent(report.files[0].relativePath).path))
    }
}
