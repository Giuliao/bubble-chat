import AppKit
import Testing
@testable import BubbleDesktop

private final class StatusMenuActionTarget: NSObject {
    var calls = 0
    @objc func selectItem(_ sender: Any?) { calls += 1 }
}

struct NativeMenuTrackingTests {
    #if compiler(>=6.4)
    @MainActor @Test func expandedPresentationRegistersWithTheSystemInsteadOfUsingAPopup() throws {
        guard #available(macOS 27.0, *) else { return }
        _ = NSApplication.shared
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        item.isVisible = false
        let menu = NSMenu()
        menu.addItem(withTitle: "设置…", action: nil, keyEquivalent: "")
        StatusMenuPlacement.attach(menu, to: item)
        let overlay = ExpandedStatusMenu(menu: menu)
        withExtendedLifetime(overlay) {
            overlay.install(on: item)
            #expect(item.expandedInterfaceDelegate === overlay)
            #expect(item.menu == nil)
        }
    }
    @MainActor @Test func expandedMenuMasksTheNativeMaterialWithTransparentCorners() throws {
        guard #available(macOS 27.0, *) else { return }
        _ = NSApplication.shared
        let view = ExpandedStatusMenu(menu: NSMenu()).makeContent(size: CGSize(width: 184, height: 156))
        let material = try #require(view as? NSVisualEffectView)
        #expect(material.material == .menu && material.blendingMode == .behindWindow)
        let mask = try #require(material.maskImage)
        let cap = try #require(material.layer?.cornerRadius)
        #expect(cap > 0)
        let insets = mask.capInsets
        #expect([insets.top, insets.left, insets.bottom, insets.right].allSatisfy { $0 == cap })
        #expect(mask.resizingMode == .stretch)
        let data = try #require(mask.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        for x in [0, bitmap.pixelsWide - 1] {
            for y in [0, bitmap.pixelsHigh - 1] {
                #expect(bitmap.colorAt(x: x, y: y)?.alphaComponent == 0)
            }
        }
        #expect(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.alphaComponent == 1)
    }

    @MainActor @Test func expandedRowsStayFlatUntilSelectedAndKeepMenuGrouping() throws {
        guard #available(macOS 27.0, *) else { return }
        _ = NSApplication.shared
        let menu = NSMenu()
        menu.addItem(withTitle: "显示聊天", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "设置…", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "隐藏项", action: nil, keyEquivalent: "").isHidden = true
        let overlay = ExpandedStatusMenu(menu: menu)
        let height = ExpandedStatusMenu.contentHeight(for: menu)
        let content = overlay.makeContent(size: NSSize(width: 184, height: height))
        let rows = content.subviews.compactMap { $0 as? ExpandedStatusMenu.MenuRow }
        #expect(rows.map(\.title) == ["显示聊天", "设置…"])
        #expect(rows.map(\.tag) == [0, 2])
        #expect(rows.allSatisfy { !$0.isBordered && $0.focusRingType == .none && !$0.hovered && !$0.keyboardSelected })
        let line = try #require(content.subviews.compactMap { $0 as? NSBox }.first)
        #expect(line.boxType == .separator)
        try #require(rows.count == 2)
        #expect(rows[1].frame.maxY < line.frame.minY && line.frame.maxY < rows[0].frame.minY)
    }
    #endif

    @Test func repeatClickHitAreaFollowsTheActualFullScreenAnchor() {
        let glyph = CGRect(x: 870, y: 874, width: 24, height: 24)
        #expect(StatusMenuPlacement.hitFrame(icon: glyph, click: CGPoint(x: 882, y: 888)) == glyph)
        let activeBarClick = CGPoint(x: -230, y: 1080)
        let target = StatusMenuPlacement.hitFrame(icon: glyph, click: activeBarClick)
        #expect(target.contains(activeBarClick))
        #expect(!target.contains(CGPoint(x: activeBarClick.x + 26, y: activeBarClick.y)))
    }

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
