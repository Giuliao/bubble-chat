import Foundation
import Testing
import AppUpdateFeature

@MainActor struct AppUpdatesTests {
    // The production updater reads/writes the host bundle's domain. Give each case a private one.
    private func withHost(configured: Bool, _ test: (Bundle, UserDefaults) throws -> Void) throws {
        let id = "local.bubble-chat.update-test.\(UUID().uuidString)"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("\(id).app")
        let contents = root.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let defaults = try #require(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id); try? FileManager.default.removeItem(at: root) }
        var info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": "Update Test", "CFBundlePackageType": "APPL",
                                   "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0.0", "SUEnableAutomaticChecks": false,
                                   "SUAutomaticallyUpdate": true, "SURequireSignedFeed": true, "SUVerifyUpdateBeforeExtraction": true]
        if configured {
            info["SUPublicEDKey"] = Data(repeating: 1, count: 32).base64EncodedString()
            info["SUFeedURL"] = "https://127.0.0.1:1/appcast.xml"
        }
        try (info as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"))
        try test(try #require(Bundle(url: root)), defaults)
    }

    @Test func defaultOffAndManualChecksAvailable() throws {
        try withHost(configured: true) { bundle, _ in
            let updates = AppUpdates(bundle: bundle)
            #expect(updates.unavailableReason == nil)
            #expect(!updates.automaticChecks && !updates.automaticDownloads)
            #expect(updates.canCheck)
            #expect(updates.version == "1.0.0")
        }
    }

    @Test func optInAndOptOutSurviveReopeningAndDoNotDisableManualChecks() throws {
        try withHost(configured: true) { bundle, _ in
            do {
                let updates = AppUpdates(bundle: bundle)
                updates.setAutomaticChecks(true)
                #expect(updates.automaticChecks && updates.automaticDownloads)
                updates.setAutomaticDownloads(false)
            }
            do {
                let reopened = AppUpdates(bundle: bundle)
                #expect(reopened.automaticChecks && !reopened.automaticDownloads)
                reopened.setAutomaticDownloads(true)
                reopened.setAutomaticChecks(false)
            }
            let reopened = AppUpdates(bundle: bundle)
            #expect(!reopened.automaticChecks && !reopened.automaticDownloads && reopened.canCheck)
        }
    }

    @Test func unconfiguredBuildCannotCheckOrOptIn() throws {
        try withHost(configured: false) { bundle, _ in
            let updates = AppUpdates(bundle: bundle)
            updates.setAutomaticChecks(true); updates.checkNow()
            #expect(updates.unavailableReason != nil)
            #expect(!updates.automaticChecks && !updates.canCheck)
        }
    }
}
