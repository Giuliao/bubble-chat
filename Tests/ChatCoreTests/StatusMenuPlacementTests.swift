import AppKit
import Testing
@testable import BubbleDesktop

struct StatusMenuPlacementTests {
    @MainActor @Test func menuIsSizedBeforeItsFirstPresentation() {
        _ = NSApplication.shared
        let menu = NSMenu()
        let title = "检查菜单首次打开时是否完整显示较长的菜单项"
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        let font = menu.font ?? NSFont.menuFont(ofSize: 0)
        let expected = ceil((title as NSString).size(withAttributes: [.font: font]).width) + 40
        StatusMenuPlacement.prepare(menu)
        let first = menu.minimumWidth
        #expect(first >= expected)
        StatusMenuPlacement.prepare(menu)
        #expect(menu.minimumWidth == first)
    }

    @MainActor @Test func preparationPreservesAnExplicitlyWiderMenu() {
        _ = NSApplication.shared
        let menu = NSMenu()
        menu.minimumWidth = 300
        menu.addItem(withTitle: "设置…", action: nil, keyEquivalent: "")
        StatusMenuPlacement.prepare(menu)
        #expect(menu.minimumWidth == 300)
    }
}
