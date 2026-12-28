import Combine
import Foundation
import Sparkle

/// Sparkle owns scheduling, installation and persistent opt-in. Do not mirror its defaults in chat configuration.
@MainActor public final class AppUpdates: ObservableObject {
    @Published public private(set) var automaticChecks = false
    @Published public private(set) var automaticDownloads = false
    @Published public private(set) var canCheck = false
    @Published public private(set) var unavailableReason: String?
    public let version: String

    private var updater: SPUUpdater?

    public init(bundle: Bundle = .main) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
        guard bundle.bundleURL.pathExtension == "app",
              let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32,
              let address = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              URL(string: address)?.scheme == "https" else {
            unavailableReason = "此构建未配置签名更新源。可前往 GitHub 查看正式版。"
            return
        }
        let driver = SPUStandardUserDriver(hostBundle: bundle, delegate: nil)
        let updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: nil)
        do { try updater.start() } catch {
            unavailableReason = "无法启动软件更新：\(error.localizedDescription)"
            return
        }
        self.updater = updater
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automaticChecks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$automaticDownloads)
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    public func setAutomaticChecks(_ enabled: Bool) { updater?.automaticallyChecksForUpdates = enabled }
    public func setAutomaticDownloads(_ enabled: Bool) { updater?.automaticallyDownloadsUpdates = enabled }
    public func checkNow() {
        guard let updater, updater.canCheckForUpdates else { return }
        updater.checkForUpdates()
    }
}
