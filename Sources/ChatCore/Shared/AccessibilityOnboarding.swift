import Foundation

/// One automatic prompt per observed period without Accessibility trust, not per build or launch.
public enum AccessibilityOnboarding {
    public enum Decision: String { case requestOnce, alreadyHandled, alreadyTrusted, storageUnavailable }

    public static func startup(root: URL, trusted: Bool) -> Decision {
        let fs = FileManager.default
        // Earlier receipts only recorded installation/onboarding, sometimes without asking at all.
        let receipt = root.appendingPathComponent("accessibility-untrusted-prompt.seen")
        if trusted {
            // Once we observe a grant, a future revocation can trigger a fresh prompt.
            if fs.fileExists(atPath: receipt.path) {
                do { try fs.removeItem(at: receipt) }
                catch { return .storageUnavailable }
            }
            return .alreadyTrusted
        }
        do {
            try fs.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Claim before invoking AX, even if two copies start concurrently.
            try Data("1\n".utf8).write(to: receipt, options: .withoutOverwriting)
            return .requestOnce
        } catch let error as CocoaError where error.code == .fileWriteFileExists && fs.fileExists(atPath: receipt.path) {
            return .alreadyHandled
        } catch {
            // If we cannot remember asking, don't risk asking on every launch.
            return .storageUnavailable
        }
    }
}
