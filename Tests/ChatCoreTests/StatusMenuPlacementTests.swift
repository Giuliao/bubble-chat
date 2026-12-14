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

    @Test func firstCallbackWithoutAnEventUsesTheActiveMenuBar() {
        let main = CGRect(x: 0, y: 0, width: 1800, height: 1000)
        let secondary = CGRect(x: -1400, y: 200, width: 1400, height: 800)
        let click = CGPoint(x: -600, y: 984)
        let point = StatusMenuPlacement.openingPoint(event: nil, cursor: click, keyboard: false,
                                                     screens: [main, secondary], barHeight: 30)
        #expect(point == click)
        let icon = CGRect(x: 1300, y: 974, width: 24, height: 26)
        let frame = StatusMenuPlacement.overlayFrame(icon: icon, click: point, size: CGSize(width: 172, height: 137), screen: secondary, usable: secondary)
        #expect(frame.midX == click.x)
        #expect(secondary.contains(frame) && frame.maxY < click.y)
        #expect(StatusMenuPlacement.hitFrame(icon: icon, click: point).contains(click))
    }

    @Test func pointerFallbackIgnoresContentAreaAndKeyboardAndPrefersTheClickEvent() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1000)
        let click = CGPoint(x: 600, y: 985)
        let moved = CGPoint(x: 720, y: 985)
        let content = CGPoint(x: 600, y: 900)
        #expect(StatusMenuPlacement.openingPoint(event: click, cursor: moved, keyboard: false, screens: [screen], barHeight: 30) == click)
        #expect(StatusMenuPlacement.openingPoint(event: content, cursor: moved, keyboard: false, screens: [screen], barHeight: 30) == moved)
        #expect(StatusMenuPlacement.openingPoint(event: nil, cursor: content, keyboard: false, screens: [screen], barHeight: 30) == nil)
        #expect(StatusMenuPlacement.openingPoint(event: nil, cursor: moved, keyboard: true, screens: [screen], barHeight: 30) == nil)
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
