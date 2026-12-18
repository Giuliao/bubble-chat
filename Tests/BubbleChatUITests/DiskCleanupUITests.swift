import XCTest

final class DiskCleanupUITests: XCTestCase {
    @MainActor func testNaturalLanguageDecisionRequiresSeparateConfirmation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("--test-disk-review")
        app.launch(); defer { app.terminate() }
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["settings.window"]
        let page = settings.descendants(matching: .any)["settings.service.bell.badge"]
        XCTAssertTrue(page.waitForExistence(timeout: 5)); page.click()
        settings.checkBoxes["settings.disk.enabled"].click()
        let scan = settings.buttons["settings.disk.scan"], review = settings.buttons["settings.disk.review"]
        if !review.exists && scan.isEnabled { scan.click() }
        XCTAssertTrue(review.waitForExistence(timeout: 5)); review.click()
        let clean = app.buttons["disk.review.clean"]
        XCTAssertTrue(clean.waitForExistence(timeout: 5)); XCTAssertFalse(clean.isEnabled)
        let field = app.descendants(matching: .any)["disk.review.instruction"]
        field.click(); field.typeText("Clean only group 1")
        app.buttons["disk.review.prepare"].click()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: clean)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        clean.click(); app.buttons["取消"].click()
        XCTAssertTrue(clean.isEnabled)
        clean.click(); app.buttons["确认永久删除"].click()
        let result = settings.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", "已删除 1 个文件", "已删除 1 个文件")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        scan.click()
        XCTAssertTrue(settings.staticTexts["本次扫描范围内没有可供分析的文件。"].waitForExistence(timeout: 5))
    }
}
