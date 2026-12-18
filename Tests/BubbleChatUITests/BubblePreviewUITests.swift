import XCTest

final class BubblePreviewUITests: XCTestCase {
    @MainActor
    func testPreviewFromPlacementSettingsShowsBubble() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        app.typeKey(",", modifierFlags: .command)

        let settings = app.windows.matching(identifier: "settings.window").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "⌘, should open Settings")
        let placement = settings.descendants(matching: .any).matching(identifier: "settings.bubble.placement").firstMatch
        XCTAssertTrue(placement.waitForExistence(timeout: 5))
        placement.click()

        let ripple = settings.descendants(matching: .any).matching(identifier: "settings.bubble.arrivalRipple").firstMatch
        XCTAssertTrue(ripple.waitForExistence(timeout: 5), "The Placement & Typing page should be selected")
        let preview = settings.buttons["settings.bubble.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let bubble = app.windows.matching(identifier: "bubble.preview.panel").firstMatch
        XCTAssertFalse(bubble.exists, "The desktop bubble should not appear before preview is requested")
        preview.click()
        XCTAssertTrue(bubble.waitForExistence(timeout: 5), "The preview must order the real caption panel on screen")
        XCTAssertFalse(bubble.frame.isEmpty, "The caption panel should have a visible layout")
    }

    @MainActor
    func testFollowCornerIsAvailableForBothFollowModes() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        app.typeKey(",", modifierFlags: .command)

        let settings = app.windows.matching(identifier: "settings.window").firstMatch
        let placement = settings.descendants(matching: .any).matching(identifier: "settings.bubble.placement").firstMatch
        XCTAssertTrue(placement.waitForExistence(timeout: 5))
        placement.click()
        let mode = settings.descendants(matching: .any).matching(identifier: "settings.bubble.placementMode").firstMatch
        let corner = settings.descendants(matching: .any).matching(identifier: "settings.bubble.followCorner").firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        XCTAssertFalse(corner.exists)

        func choose(_ title: String, in picker: XCUIElement) {
            picker.click()
            let option = app.menuItems[title].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.click()
        }

        choose("跟随当前窗口", in: mode)
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        choose("右下", in: corner)
        choose("跟随焦点元素", in: mode)
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        XCTAssertEqual(corner.value as? String, "右下")
    }
}
