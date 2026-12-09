import AppKit
import Testing
import BubbleDesktop

struct StatusMenuPlacementTests {
    @Test func alignsMenuCenterToIconNotCursorOrMainDisplay() {
        let screen = CGRect(x: -1500, y: 180, width: 1500, height: 930)
        let icon = CGRect(x: -580, y: 1110, width: 26, height: 24)
        for width: CGFloat in [120, 168, 245] {
            let anchor = StatusMenuPlacement.anchor(button: icon, menuWidth: width, usable: screen, rtl: false)
            #expect(anchor.x + width/2 == icon.midX)
            #expect(anchor.y == icon.minY - 1)
            let rtl = StatusMenuPlacement.anchor(button: icon, menuWidth: width, usable: screen, rtl: true)
            #expect(rtl.x - width/2 == icon.midX)
        }
    }
    @MainActor @Test func coldClickAndSecondClickMatchWithNativeMenu() {
        // Use an NSMenu which has never been presented, not a precomputed menu width.
        _ = NSApplication.shared
        let menu = NSMenu(); for title in ["显示 / 隐藏聊天", "气泡设置…", "主动提醒…", "打开配置目录", "退出 Buble Chat"] { menu.addItem(withTitle: title, action: nil, keyEquivalent: "") }
        let expected = CGRect(x: -584, y: 930, width: 26, height: 24)
        let pointer = CGPoint(x: expected.minX + 8, y: expected.minY + 17)
        let stale = expected.offsetBy(dx: 78, dy: -9)
        let first = StatusMenuPlacement.resolveButton(reported: stale, pointer: pointer, localHit: CGPoint(x: 8, y: 17))
        let next = StatusMenuPlacement.resolveButton(reported: expected, pointer: pointer, localHit: nil)
        #expect(first == expected && next == expected)
        let screen = CGRect(x: -1440, y: 30, width: 1440, height: 900)
        let coldWidth = StatusMenuPlacement.prepare(menu); let cold = StatusMenuPlacement.anchor(button: first, menuWidth: coldWidth, usable: screen, rtl: false)
        let warmWidth = StatusMenuPlacement.prepare(menu); let warm = StatusMenuPlacement.anchor(button: next, menuWidth: warmWidth, usable: screen, rtl: false)
        #expect(coldWidth >= menu.minimumWidth && coldWidth == warmWidth); #expect(cold == warm && cold.x + coldWidth/2 == expected.midX)
    }
    @Test func missingLocalCoordinatesAndKeyboardActivation() {
        let proxy = CGRect(x: 777, y: 886, width: 26, height: 24)
        let click = CGPoint(x: -500, y: 700)
        let recovered = StatusMenuPlacement.resolveButton(reported: proxy, pointer: click, localHit: CGPoint(x: 900, y: -40))
        #expect(recovered.midX == click.x && recovered.midY == click.y)
        #expect(StatusMenuPlacement.resolveButton(reported: proxy, pointer: nil, localHit: nil) == proxy)
    }
    @Test func keepsMenuOnClickedScreenAtEitherEdge() {
        let screen = CGRect(x: 1440, y: -120, width: 1200, height: 900)
        for dx: CGFloat in [0, 1174] {
            let icon = CGRect(x: screen.minX + dx, y: screen.maxY, width: 26, height: 24)
            let p = StatusMenuPlacement.anchor(button: icon, menuWidth: 160, usable: screen, rtl: false)
            #expect(p.x >= screen.minX && p.x + 160 <= screen.maxX)
            #expect((p.x...(p.x + 160)).contains(icon.midX))
        }
    }
}
