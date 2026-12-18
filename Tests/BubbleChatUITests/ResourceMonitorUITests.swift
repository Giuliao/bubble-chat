import XCTest

final class ResourceMonitorUITests: XCTestCase {
    @MainActor func testCPUConsentDoesNotEnableMemoryNameSharing() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch(); defer { app.terminate() }
        app.typeKey(",", modifierFlags: .command)
        let window = app.windows["settings.window"]
        let page = window.descendants(matching: .any)["settings.service.bell.badge"]
        XCTAssertTrue(page.waitForExistence(timeout: 5)); page.click()
        let cpu = window.checkBoxes["settings.cpu.enabled"], memory = window.checkBoxes["settings.memory.enabled"]
        let cpuNames = window.checkBoxes["settings.cpu.names"], memoryNames = window.checkBoxes["settings.memory.names"]
        let advice = window.checkBoxes["settings.monitor.advice"]
        XCTAssertTrue(memory.waitForExistence(timeout: 5))
        XCTAssertFalse(cpuNames.isEnabled); XCTAssertFalse(memoryNames.isEnabled)
        cpu.click(); advice.click(); cpuNames.click()
        XCTAssertFalse(memoryNames.isEnabled)
        memory.click(); XCTAssertTrue(memoryNames.isEnabled)
        XCTAssertEqual(memoryNames.value as? Int, 0)
        memoryNames.click(); XCTAssertEqual(memoryNames.value as? Int, 1)
        advice.click()
        XCTAssertFalse(cpuNames.isEnabled); XCTAssertFalse(memoryNames.isEnabled)
    }
}
