import XCTest

@MainActor
final class AgentPagerE2EUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testPairingScreenManualValidationError() {
        let app = XCUIApplication()
        app.launchArguments = ["--unpair"]
        app.launch()

        XCTAssertTrue(app.staticTexts["AGENTPAGER"].waitForExistence(timeout: 5))
        let input = app.textViews["pairing-manual-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("not-valid-json")

        let connectButton = app.buttons["pairing-connect-button"]
        XCTAssertTrue(connectButton.isEnabled)
        connectButton.tap()

        XCTAssertTrue(app.staticTexts["pairing-error-text"].waitForExistence(timeout: 3))
    }

    func testLiveBridgeApprovalSettingsDashboardAndUnpair() throws {
        let pairingB64 = ProcessInfo.processInfo.environment["E2E_PAIRING_B64"] ?? ""
        try XCTSkipIf(pairingB64.isEmpty, "跳过需要本地 Bridge 服务的实时 E2E 用例")

        let app = XCUIApplication()
        app.launchArguments = ["--pairing-base64", pairingB64]
        app.launch()

        // 1. 审批任务自动置顶展开并点击「允许」
        let approveButton = app.buttons["approve-button-task-approval"]
        XCTAssertTrue(approveButton.waitForExistence(timeout: 8))
        approveButton.tap()

        // 2. 切换到额度状态面板并点选 30 天
        let switchButton = app.buttons["top-switch-view-button"]
        XCTAssertTrue(switchButton.waitForExistence(timeout: 5))
        switchButton.tap()
        XCTAssertTrue(app.staticTexts["CODEX 额度"].waitForExistence(timeout: 5))

        let thirtyDays = app.buttons["显示最近 30 天用量"]
        XCTAssertTrue(thirtyDays.waitForExistence(timeout: 5))
        thirtyDays.tap()

        // 3. 打开设置面板并验证关键状态项与解除配对
        let settingsButton = app.buttons["top-settings-button"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.tap()
        XCTAssertTrue(app.staticTexts["已连接"].waitForExistence(timeout: 5))

        let unpairButton = app.buttons["settings-unpair-button"]
        XCTAssertTrue(unpairButton.waitForExistence(timeout: 5))
        unpairButton.tap()

        // 4. 回到配对界面
        XCTAssertTrue(app.staticTexts["AGENTPAGER"].waitForExistence(timeout: 5))
    }
}
