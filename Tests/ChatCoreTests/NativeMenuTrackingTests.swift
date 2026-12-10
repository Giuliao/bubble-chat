import AppKit
import Testing
import BubbleDesktop

private final class StatusMenuActionTarget: NSObject {
    var calls = 0
    @objc func selectItem(_ sender: Any?) { calls += 1 }
}

struct NativeMenuTrackingTests {
    @MainActor @Test func menuIsOwnedByTheStatusItemAndKeepsItsActionTarget() throws {
        let app = NSApplication.shared
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        item.isVisible = false
        let menu = NSMenu()
        let target = StatusMenuActionTarget()
        let action = #selector(StatusMenuActionTarget.selectItem(_:))
        let settings = menu.addItem(withTitle: "设置…", action: action, keyEquivalent: "")
        settings.target = target

        StatusMenuPlacement.attach(menu, to: item)

        let attached = try #require(item.menu)
        #expect(attached === menu)
        #expect(attached.minimumWidth >= 144)
        #expect(attached.items.first?.target === target)
        #expect(app.sendAction(action, to: attached.items.first?.target, from: settings))
        #expect(target.calls == 1)
    }
}
