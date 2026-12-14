import CompanionFeature
import Foundation
import ApplicationServices

/// One bounded AX lookup, never an observer or a traversal of the UI tree.
enum ForegroundTitleReader {
    private static let queue = DispatchQueue(label: "bubble.foreground-title", qos: .utility)
    static var authorized: Bool { AXIsProcessTrusted() }
    static func requestAuthorization() {
        guard !authorized else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
    static func title(pid: pid_t) async -> String? {
        guard !Task.isCancelled, authorized else { return nil }
        return await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: read(pid: pid)) }
        }
    }
    private static func read(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        let element = window as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
