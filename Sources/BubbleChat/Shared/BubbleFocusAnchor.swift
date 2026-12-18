import AppKit
import ApplicationServices
import ChatCore

/// Resolves geometry only while the presenter has bubbles, independently of its animation clock.
@MainActor final class BubbleFocusAnchor {
    private let queue = DispatchQueue(label: "bubble.focus-geometry", qos: .userInitiated)
    private var placement: BubblePlacement = .fixed
    private var generation = UUID()
    private var inFlight = false
    private var nextSample: TimeInterval = 0
    private var quartzFrame: CGRect?
    private var ownFrame: CGRect?
    private(set) var ready = false

    func reset(_ placement: BubblePlacement = .fixed) {
        self.placement = placement
        generation = UUID(); nextSample = 0; quartzFrame = nil; ownFrame = nil; ready = false
    }

    func sample(_ placement: BubblePlacement, now: TimeInterval) {
        if self.placement != placement { reset(placement) }
        guard placement != .fixed, !inFlight, now >= nextSample else { return }
        nextSample = now + 0.25
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            ownFrame = nil; quartzFrame = nil; ready = true; return
        }
        if pid == ProcessInfo.processInfo.processIdentifier {
            ownFrame = NSApp.keyWindow?.frame; quartzFrame = nil; ready = true; return
        }
        guard AXIsProcessTrusted() else {
            ownFrame = nil; quartzFrame = nil; ready = true; return
        }
        inFlight = true
        let token = generation, useElement = placement == .focusedElement
        queue.async { [weak self] in
            let result = Self.read(pid: pid, useElement: useElement)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.inFlight = false
                guard self.generation == token else { return }
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, AXIsProcessTrusted() else {
                    self.nextSample = 0; return
                }
                self.ownFrame = nil; self.quartzFrame = result; self.ready = true
            }
        }
    }

    func frame(primaryTop: CGFloat) -> CGRect? {
        ownFrame ?? quartzFrame.map { BubbleLayout.appKitFrame($0, primaryTop: primaryTop) }
    }

    private nonisolated static func read(pid: pid_t, useElement: Bool) -> CGRect? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.10)
        guard let window = element(kAXFocusedWindowAttribute, in: app), let windowFrame = bounds(window) else { return nil }
        if useElement, let element = element(kAXFocusedUIElementAttribute, in: app),
           let frame = bounds(element), !windowFrame.intersection(frame).isEmpty {
            return windowFrame.intersection(frame)
        }
        return windowFrame
    }

    private nonisolated static func element(_ attribute: String, in app: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private nonisolated static func bounds(_ element: AXUIElement) -> CGRect? {
        AXUIElementSetMessagingTimeout(element, 0.10)
        var values: CFArray?
        let keys = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(element, keys, [], &values) == .success,
              let pair = values as? [AnyObject], pair.count == 2,
              pair.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }) else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(pair[0] as! AXValue, .cgPoint, &point), AXValueGetValue(pair[1] as! AXValue, .cgSize, &size),
              [point.x, point.y, size.width, size.height].allSatisfy(\.isFinite), size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }
}
