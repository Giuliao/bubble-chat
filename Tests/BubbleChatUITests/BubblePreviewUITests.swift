import XCTest

final class BubblePreviewUITests: XCTestCase {
    @MainActor
    func testSwitchDockIconBothWays() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["settings.window"]
        let cool = settings.buttons["settings.appIcon.cool"], warm = settings.buttons["settings.appIcon.warm"]
        func expectSelected(_ button: XCUIElement) {
            let selected = NSPredicate(format: "value == %@", "已选中")
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: button)], timeout: 5), .completed)
        }
        XCTAssertTrue(warm.waitForExistence(timeout: 5))
        expectSelected(cool)
        warm.click(); expectSelected(warm)
        XCTAssertEqual(cool.value as? String, "未选中")
        cool.click(); expectSelected(cool)
        XCTAssertEqual(warm.value as? String, "未选中")
    }

    @MainActor
    func testGlassStrengthCanBeChangedAndResetIndependently() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        app.activate()
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["settings.window"]
        let chat = window.sliders["settings.chat.blur"], bubble = window.sliders["settings.bubble.blur"]
        let chatGlass = window.checkBoxes["settings.chat.glass"], bubbleGlass = window.checkBoxes["settings.bubble.glass"]
        let resetChat = window.buttons["恢复聊天毛玻璃模糊度默认值"], resetBubble = window.buttons["恢复气泡毛玻璃模糊度默认值"]
        func expectEnabled(_ enabled: Bool, _ control: XCUIElement) {
            let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == %@", NSNumber(value: enabled)), object: control)
            XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: 5), .completed)
        }
        XCTAssertTrue(chatGlass.waitForExistence(timeout: 5))
        XCTAssertFalse(chat.exists)
        let appearance = window.scrollViews.containing(.checkBox, identifier: "settings.chat.glass").firstMatch
        appearance.scroll(byDeltaX: 0, deltaY: -appearance.frame.height * 2)
        chatGlass.click()
        XCTAssertTrue(chat.waitForExistence(timeout: 5))
        chat.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).click()
        expectEnabled(true, resetChat)
        XCTAssertFalse(bubble.exists)
        bubbleGlass.click()
        XCTAssertTrue(bubble.waitForExistence(timeout: 5))
        expectEnabled(false, resetBubble)
        bubble.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).click()
        expectEnabled(true, resetBubble)
        chatGlass.click(); chatGlass.click()
        XCTAssertTrue(chat.waitForExistence(timeout: 5))
        expectEnabled(true, resetChat)
        resetChat.click(); expectEnabled(false, resetChat)
        expectEnabled(true, resetBubble)
    }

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
    func testMarkdownSampleStillOpensItsOwnPreview() {
        let app = XCUIApplication()
        app.launch(); defer { app.terminate() }
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["settings.window"]
        let markdown = settings.buttons["settings.bubble.previewMarkdown"]
        XCTAssertTrue(markdown.waitForExistence(timeout: 5))
        markdown.click()
        XCTAssertTrue(app.windows["bubble.preview.panel"].waitForExistence(timeout: 5))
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
        let hold = settings.descendants(matching: .any).matching(identifier: "settings.bubble.holdFocusWhileVisible").firstMatch
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        XCTAssertFalse(corner.exists)
        XCTAssertFalse(hold.exists)

        func choose(_ title: String, in picker: XCUIElement) {
            picker.click()
            let option = app.menuItems[title].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.click()
        }

        choose("跟随当前窗口", in: mode)
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        choose("右下", in: corner)
        XCTAssertFalse(hold.exists)
        choose("跟随焦点元素", in: mode)
        XCTAssertTrue(corner.waitForExistence(timeout: 5))
        XCTAssertEqual(corner.value as? String, "右下")
        XCTAssertTrue(hold.waitForExistence(timeout: 5))
        XCTAssertEqual(hold.value as? String, "1")
        hold.click()
        choose("跟随当前窗口", in: mode)
        XCTAssertFalse(hold.exists)
        choose("跟随焦点元素", in: mode)
        XCTAssertTrue(hold.waitForExistence(timeout: 5))
        XCTAssertEqual(hold.value as? String, "0")
    }
}
