import AppKit
import Testing
import BubbleDesktop

/// Interactive desktop opt-in: present a harmless menu twice, observe its native frame while
/// tracking and cancel it, without synthesizing mouse input or interacting with other apps.
struct NativeMenuTrackingTests {
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["BUBLE_TEST_MENU_TRACKING"] == "1"))
    func firstAndSecondPresentationStayUnderAnchor() throws {
        _ = NSApplication.shared
        let display = try #require(NSScreen.screens.first)
        let icon = CGRect(x: display.visibleFrame.midX + 120, y: display.visibleFrame.maxY, width: 26, height: 22)
        let menu = NSMenu()
        for title in ["显示 / 隐藏聊天", "气泡设置…", "主动提醒…", "打开配置目录", "退出 Buble Chat"] {
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        }
        let rtl = NSApp.userInterfaceLayoutDirection == .rightToLeft
        var frames: [CGRect] = []
        for _ in 0..<2 {
            let point = StatusMenuPlacement.anchor(button: icon, menuWidth: StatusMenuPlacement.prepare(menu), usable: display.visibleFrame, rtl: rtl)
            let observe: @MainActor @Sendable () -> Void = {
                frames.append(menu.accessibilityFrame())
                menu.cancelTrackingWithoutAnimation()
            }
            let timer = Timer(timeInterval: 0.30, repeats: false) { _ in
                MainActor.assumeIsolated { observe() }
            }
            RunLoop.main.add(timer, forMode: .common)
            _ = menu.popUp(positioning: nil, at: point, in: nil)
            timer.invalidate()
        }
        try #require(frames.count == 2)
        for frame in frames {
            #expect(frame.width > 100 && frame.height > 80)
            #expect(abs(frame.midX - icon.midX) <= 8)
        }
        #expect(abs(frames[0].midX - frames[1].midX) <= 2)
    }
}
