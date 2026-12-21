import XCTest

final class ChatWindowUITests: XCTestCase {
    @MainActor func testShortcutOpensOverSettingsAndCommandWClosesOnlyChatAndKeepsDraft() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["settings.window"], chat = app.windows["chat.window"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let page = settings.descendants(matching: .any).matching(identifier: "settings.chatShortcut").firstMatch
        page.click()
        // Never replace an already registered shortcut in the user's desktop session.
        let modifiers = settings.popUpButtons["修饰键"], key = settings.popUpButtons["按键"]
        modifiers.click(); app.menuItems["⌃⌥⇧⌘"].click()
        key.click(); app.menuItems["J"].click()
        settings.buttons["settings.chatShortcut.apply"].click()
        let flags: XCUIElement.KeyModifierFlags = [.control, .option, .shift, .command]
        app.typeKey("j", modifierFlags: flags)
        XCTAssertTrue(chat.waitForExistence(timeout: 5))
        XCTAssertTrue(chat.frame.intersects(settings.frame))
        let input = chat.textViews["消息"]
        input.click(); input.typeText("private test draft")
        app.typeKey("j", modifierFlags: flags)
        XCTAssertTrue(chat.exists)
        app.typeKey("w", modifierFlags: .command)
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: chat)
        XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed)
        XCTAssertTrue(settings.exists)
        app.typeKey("j", modifierFlags: flags)
        XCTAssertTrue(chat.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "private test draft")
    }
}
