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
    @Test func upgradingWithoutActualTrustPromptsOnceDespiteLegacyReceipt() throws {
        try withRoot { root in
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for legacy in ["app.json", "diagnostics.log", "accessibility-onboarding.seen"] {
                try Data().write(to: root.appendingPathComponent(legacy))
            }
            #expect(AccessibilityOnboarding.startup(root: root, trusted: false) == .requestOnce)
            #expect(AccessibilityOnboarding.startup(root: root, trusted: false) == .alreadyHandled)
        }
    }
    @Test func trustedStartupNeverPromptsAndLaterRevocationCanPromptOnce() throws {
        try withRoot { root in
            #expect(AccessibilityOnboarding.startup(root: root, trusted: true) == .alreadyTrusted)
            #expect(AccessibilityOnboarding.startup(root: root, trusted: false) == .requestOnce)
            #expect(AccessibilityOnboarding.startup(root: root, trusted: true) == .alreadyTrusted)
            #expect(AccessibilityOnboarding.startup(root: root, trusted: false) == .requestOnce)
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
