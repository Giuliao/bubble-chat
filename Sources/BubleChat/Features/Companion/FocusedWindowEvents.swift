import AppKit
import ApplicationServices

/// Only observe window focus notifications on the current foreground app. No UI values are read here.
@MainActor final class FocusedWindowEvents {
    private var observer: AXObserver?
    private var pid: pid_t?
    private let changed: (pid_t) -> Void
    init(changed: @escaping (pid_t) -> Void) { self.changed = changed }

    func follow(_ next: pid_t?) -> String {
        if let next, pid == next && ForegroundTitleReader.authorized { return "already_subscribed" }
        stop()
        guard let next, ForegroundTitleReader.authorized else { return "accessibility_not_granted" }
        let app = AXUIElementCreateApplication(next)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var observer: AXObserver?
        let callback: AXObserverCallback = { source, _, _, info in
            guard let info else { return }
            MainActor.assumeIsolated {
                let owner = Unmanaged<FocusedWindowEvents>.fromOpaque(info).takeUnretainedValue()
                if let active = owner.observer, CFEqual(active, source), let pid = owner.pid { owner.changed(pid) }
            }
        }
        let created = AXObserverCreate(next, callback, &observer)
        guard created == .success, let observer else { return "observer_failed code=\(created.rawValue)" }
        let added = AXObserverAddNotification(observer, app, kAXFocusedWindowChangedNotification as CFString,
                  Unmanaged.passUnretained(self).toOpaque())
        guard added == .success else { return "subscribe_failed code=\(added.rawValue)" }
        self.observer = observer; pid = next
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        return "subscribed"
    }

    func stop() {
        if let observer {
            // Releasing the observer drops its registrations. Detach its source before releasing self's callback context.
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil; pid = nil
    }
}
