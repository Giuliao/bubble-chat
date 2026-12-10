import Foundation
import Testing
import ChatCore

struct AccessibilityOnboardingTests {
    private func withRoot(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    @Test func deniedOrIgnoredDoesNotPromptOnRelaunch() throws {
        try withRoot { root in
            #expect(AccessibilityOnboarding.startup(root: root, trusted: false) == .requestOnce)
            // No in-memory singleton, version key or authorization change between launches.
            for _ in 0..<3 {
                #expect(AccessibilityOnboarding.startup(root: root, trusted: false) == .alreadyHandled)
            }
        }
    }
    @Test func existingInstallationNeverGetsAnUpgradePrompt() throws {
        for legacy in ["app.json", "diagnostics.log", "diagnostics.previous.log"] {
            try withRoot { root in
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                let old = root.appendingPathComponent(legacy)
                try Data().write(to: old)
                #expect(AccessibilityOnboarding.startup(root: root, trusted: false) == .existingInstall)
                try FileManager.default.removeItem(at: old)
                #expect(AccessibilityOnboarding.startup(root: root, trusted: false) == .alreadyHandled)
            }
        }
    }
    @Test func revocationDoesNotRestartOnboarding() throws {
        try withRoot { root in
            #expect(AccessibilityOnboarding.startup(root: root, trusted: true) == .alreadyTrusted)
            #expect(AccessibilityOnboarding.startup(root: root, trusted: false) == .alreadyHandled)
        }
    }
    @Test func noPromptWhenReceiptCannotBeWritten() throws {
        try withRoot { root in
            try Data().write(to: root)
            #expect(AccessibilityOnboarding.startup(root: root, trusted: false) == .storageUnavailable)
        }
    }
}
