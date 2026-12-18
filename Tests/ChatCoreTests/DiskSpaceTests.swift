import Foundation
import Testing
@testable import MonitoringFeature

struct DiskSpaceTests {
    private let fm = FileManager.default
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func temporaryHome() throws -> URL {
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        return home
    }
    @discardableResult private func seed(_ home: URL, _ path: String, age: Double = 31, bytes: Int = 8192) throws -> URL {
        let file = home.appendingPathComponent(path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: bytes).write(to: file)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-age * 86_400)], ofItemAtPath: file.path)
        return file
    }
    @Test func settingsMigrationAndPersistence() throws {
        let old = Data(#"{"cpuEnabled":true,"weatherEnabled":true,"piAdviceEnabled":false,"temperatureChange":8,"latitude":20,"longitude":120}"#.utf8)
        var options = try JSONDecoder().decode(MonitorOptions.self, from: old)
        #expect(options.cpuEnabled && options.weatherEnabled && options.temperatureChange == 8)
        #expect(!options.diskSettings.enabled && options.diskSettings.effectiveGB == 20)
        options.diskSettings.enabled = true; options.diskSettings.thresholdGB = 123
        #expect(try JSONDecoder().decode(MonitorOptions.self, from: JSONEncoder().encode(options)) == options)
        options.diskSettings.thresholdGB = Int.max
        #expect(options.diskSettings.effectiveGB == 20)
    }
    @Test func strictDecimalGBTriggerAndRearm() {
        var rule = DiskSpaceRule()
        func sample(_ bytes: Int64?, threshold: Int = 20) -> Bool {
            rule.shouldAnalyze(available: bytes, thresholdGB: threshold)
        }
        #expect(!sample(20_000_000_000))
        #expect(sample(19_999_999_999))
        #expect(!sample(nil))
        #expect(!sample(0))
        #expect(!sample(21_000_000_000))
        #expect(sample(21_000_000_000, threshold: 25))
    }
    @Test func inventoryIsReadOnlyAndNotAPresetListOfDeletableTypes() async throws {
        let home = try temporaryHome(); defer { try? fm.removeItem(at: home) }
        let brew = try seed(home, "Library/Caches/Homebrew/downloads/pkg.tar.gz", bytes: 131_072)
        let log = try seed(home, "Library/Logs/demo/old.log")
        let wheel = try seed(home, "Library/Caches/pip/wheels/a/demo.whl")
        let report = try seed(home, "Library/Logs/DiagnosticReports/demo.ips")
        for path in ["Downloads/installer.pkg", "Documents/demo.log", "Library/Logs/notes.txt", "Library/Logs/.hidden/demo.log", "Library/Logs/private.ips"] { try seed(home, path) }
        try seed(home, "Library/Logs/today.log", age: 0)
        try seed(home, "Library/Logs/boundary.log", age: 30)
        let linked = try seed(home, "Library/Logs/shared.log")
        try fm.linkItem(at: linked, to: home.appendingPathComponent("original"))
        try fm.createSymbolicLink(at: home.appendingPathComponent("Library/Logs/alias.log"), withDestinationURL: log)
        try fm.createSymbolicLink(at: home.appendingPathComponent("Library/Logs/alias-dir"), withDestinationURL: home.appendingPathComponent("Documents"))
        let service = DiskCleanupService(home: home)
        let result = try await service.analyze(now: now)
        #expect(!result.incomplete && !result.limited)
        let expected = Set([brew, log, wheel, report].map(\.lastPathComponent) + ["installer.pkg", "notes.txt", "private.ips", "today.log", "boundary.log"])
        #expect(Set(result.files.map { ($0.relativePath as NSString).lastPathComponent }) == expected)
        #expect(result.files.map(\.bytes) == result.files.map(\.bytes).sorted(by: >))
        let none = await service.cleanConfirmed(result, selected: [UUID()])
        #expect(none.removed == 0 && result.files.allSatisfy { fm.fileExists(atPath: home.appendingPathComponent($0.relativePath).path) })
        let capped = try await DiskCleanupService(home: home, entryLimit: 100, resultLimit: 1).analyze(now: now)
        #expect(capped.files.count == 1 && capped.limited && capped.files.first?.relativePath == result.files.first?.relativePath)
    }
    @Test func onlyUnchangedConfirmedFilesAreRemoved() async throws {
        let home = try temporaryHome(); defer { try? fm.removeItem(at: home) }
        let paths = ["delete", "keep", "modified", "replacement", "gone"]
        let urls = try paths.map { try seed(home, "Library/Logs/\($0).log") }
        let service = DiskCleanupService(home: home)
        let report = try await service.analyze(now: now)
        #expect(report.files.count == 5)
        try Data("updated".utf8).write(to: urls[2]); try fm.removeItem(at: urls[3]); try fm.createSymbolicLink(at: urls[3], withDestinationURL: urls[1]); try fm.removeItem(at: urls[4])
        let selected = report.files.filter { !$0.relativePath.hasSuffix("keep.log") }.map(\.id)
        try seed(home, "Library/Logs/new.log")
        let result = await service.cleanConfirmed(report, selected: Set(selected))
        #expect(result.removed == 1 && result.skipped == 3 && result.failed == 0)
        #expect(!fm.fileExists(atPath: urls[0].path) && fm.fileExists(atPath: urls[1].path))
        #expect(try String(contentsOf: urls[2], encoding: .utf8) == "updated")
        #expect(fm.fileExists(atPath: home.appendingPathComponent("Library/Logs/new.log").path))
    }
    @Test func renamedParentAndSymlinkRootAreNotTraversed() async throws {
        let home = try temporaryHome(); defer { try? fm.removeItem(at: home) }
        try seed(home, "Library/Logs/old.log")
        let service = DiskCleanupService(home: home)
        let report = try await service.analyze(now: now)
        let root = home.appendingPathComponent("Library/Logs"), moved = home.appendingPathComponent("moved")
        try fm.moveItem(at: root, to: moved); try fm.createSymbolicLink(at: root, withDestinationURL: moved)
        let result = await service.cleanConfirmed(report, selected: Set(report.files.map(\.id)))
        #expect(result.skipped == 1 && result.removed == 0)
        #expect(fm.fileExists(atPath: moved.appendingPathComponent("old.log").path))
        let scan = try await service.analyze(now: now)
        #expect(scan.files.isEmpty && scan.incomplete)
    }
}
