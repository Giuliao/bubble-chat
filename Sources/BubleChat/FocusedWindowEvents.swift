import AppKit
import ApplicationServices

/// Only observe window focus notifications on the current foreground app. No UI values are read here.
@MainActor final class FocusedWindowEvents {
    private var observer: AXObserver?
    private var pid: pid_t?
    private let changed: (pid_t) -> Void
    init(changed: @escaping (pid_t) -> Void) { self.changed = changed }

    func follow(_ next: pid_t?) {
        if pid == next && (next == nil || ForegroundTitleReader.authorized) { return }
        stop()
        guard let next, ForegroundTitleReader.authorized else { return }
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
        guard AXObserverCreate(next, callback, &observer) == .success, let observer,
              AXObserverAddNotification(observer, app, kAXFocusedWindowChangedNotification as CFString,
                  Unmanaged.passUnretained(self).toOpaque()) == .success else { return }
        self.observer = observer; pid = next
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    func stop() {
        if let observer {
            // Releasing the observer drops its registrations. Detach its source before releasing self's callback context.
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil; pid = nil
    }
}
