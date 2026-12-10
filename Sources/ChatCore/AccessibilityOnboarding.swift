import Foundation

/// The receipt tracks onboarding, never macOS permission. Call before the app creates config or log files.
public enum AccessibilityOnboarding {
    public enum Decision: String { case requestOnce, alreadyHandled, alreadyTrusted, existingInstall, storageUnavailable }

    public static func startup(root: URL, trusted: Bool) -> Decision {
        let fs = FileManager.default
        let receipt = root.appendingPathComponent("accessibility-onboarding.seen")
        if fs.fileExists(atPath: receipt.path) { return .alreadyHandled }
        // Pre-receipt builds created app.json on startup. Treat upgrades conservatively even if old logs rotated.
        let existing = ["app.json", "diagnostics.log", "diagnostics.previous.log"].contains {
            fs.fileExists(atPath: root.appendingPathComponent($0).path)
        }
        do {
            try fs.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Claim before invoking AX. Also safe if two copies start concurrently, or the user quits at the prompt.
            try Data("1\n".utf8).write(to: receipt, options: .withoutOverwriting)
        } catch let error as CocoaError where error.code == .fileWriteFileExists && fs.fileExists(atPath: receipt.path) {
            return .alreadyHandled
        } catch {
            // If we cannot remember asking, don't risk asking on every launch.
            return .storageUnavailable
        }
        if trusted { return .alreadyTrusted }
        return existing ? .existingInstall : .requestOnce
    }
}
