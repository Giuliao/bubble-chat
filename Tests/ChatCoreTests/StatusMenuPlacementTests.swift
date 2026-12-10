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

    @Test func fullScreenOverlayStaysBelowTheIconWithOrWithoutMenuBarInset() {
        let screen = CGRect(x: -1600, y: 80, width: 1600, height: 900)
        let icon = CGRect(x: -390, y: 950, width: 30, height: 30)
        let size = CGSize(width: 180, height: 137)
        for usable in [screen, CGRect(x: -1600, y: 80, width: 1600, height: 870)] {
            let frame = StatusMenuPlacement.overlayFrame(icon: icon, click: nil, size: size, screen: screen, usable: usable)
            #expect(usable.contains(frame))
            #expect(frame.midX == icon.midX && frame.maxY == icon.minY - 4)
        }
    }

    @Test func firstClickCanCorrectAStaleProxyOnTheOtherDisplay() {
        let screen = CGRect(x: -1500, y: 0, width: 1500, height: 960)
        let icon = CGRect(x: 750, y: 870, width: 28, height: 26)
        let click = CGPoint(x: -22, y: 946)
        let frame = StatusMenuPlacement.overlayFrame(icon: icon, click: click, size: CGSize(width: 172, height: 137), screen: screen, usable: screen)
        #expect(frame.maxX == -4)
        #expect(frame.maxY < click.y)
        #expect(screen.contains(frame))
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
