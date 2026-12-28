import XCTest

final class SoftwareUpdateUITests: XCTestCase {
    @MainActor func testUnconfiguredBuildExplainsWhyUpdateControlsAreDisabled() {
        let app = XCUIApplication()
        app.launch()
        defer { app.terminate() }
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["settings.window"]
        let page = settings.descendants(matching: .any).matching(identifier: "settings.updates").firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        page.click()
        let toggle = settings.checkBoxes["updates.automatic"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertFalse(toggle.isEnabled)
        XCTAssertFalse(settings.buttons["updates.checkNow"].isEnabled)
        XCTAssertTrue(settings.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "未配置签名更新源", "未配置签名更新源")).firstMatch.exists)
    }
}
