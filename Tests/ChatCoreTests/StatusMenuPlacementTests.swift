import CoreGraphics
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
