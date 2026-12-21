import AppKit
import ApplicationServices
import ChatCore

/// Snapshot the opening context before ordering the panel (including a Dock reopen).
@MainActor enum ChatWindowPlacement {
    static func openingFrame(size: CGSize, excludingPanel number: Int) async -> CGRect? {
        let screens = NSScreen.screens
        guard let primaryTop = screens.first?.frame.maxY else { return nil }
        let fallback = screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? screens[0]
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownWindow = NSApp.keyWindow
        let ownTarget = pid == ownPID && ownWindow?.isVisible == true && ownWindow?.windowNumber != number ? ownWindow?.frame : nil
        let target: CGRect?
        if let ownTarget {
            target = ownTarget
        } else {
            let quartz = await Task.detached(priority: .userInitiated) { () -> CGRect? in
                // Accessibility is optional; never prompt for it just to open the chat.
                if let pid, pid != ownPID, AXIsProcessTrusted(),
                   let focused = FocusedWindowGeometry.read(pid: pid, useElement: false) { return focused }
                return frontWindowBounds(pid: pid == ownPID ? nil : pid, excluding: ownPID)
            }.value
            target = quartz.map { BubbleLayout.appKitFrame($0, primaryTop: primaryTop) }
        }
        let screen = target.flatMap { BubbleLayout.screenIndex(for: $0, screens: screens.map(\.frame)) }.map { screens[$0] } ?? fallback
        return frame(size: size, target: target, visible: screen.visibleFrame)
    }

    // WindowServer orders this list front to back. Only use owner, layer and bounds; no titles or pixels.
    private nonisolated static func frontWindowBounds(pid: pid_t?, excluding ownPID: pid_t) -> CGRect? {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for row in rows {
            guard let owner = row[kCGWindowOwnerPID as String] as? pid_t, owner != ownPID,
                  pid == nil || owner == pid, row[kCGWindowLayer as String] as? Int == 0,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), !rect.isEmpty else { continue }
            return rect
        }
        return nil
    }

    nonisolated static func frame(size: CGSize, target: CGRect?, visible: CGRect) -> CGRect {
        let width = min(size.width, visible.width), height = min(size.height, visible.height)
        let overlap = target?.intersection(visible)
        let anchor = overlap.flatMap { $0.isEmpty ? nil : $0 } ?? visible
        return CGRect(x: max(visible.minX, min(anchor.midX - width / 2, visible.maxX - width)),
                      y: max(visible.minY, min(anchor.midY - height / 2, visible.maxY - height)),
                      width: width, height: height)
    }
}
