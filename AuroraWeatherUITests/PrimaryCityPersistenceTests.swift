import XCTest

/// 公開都市を使う本体統合QA。個人データのない専用Simulatorでのみ実行。
@MainActor final class PrimaryCityPersistenceTests: XCTestCase {
    func testSelectedCityRemainsAfterRelaunch() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_PRIMARY_CITY_QA"] == "1", "専用Simulatorのみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP", "-SoradamaQASeasonalDate", "2026-09-20"]
        app.launch()
        defer { app.terminate() }
        let next = app.buttons["onboarding.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 15), "空の専用Simulatorで実行する")
        next.tap()
        let second = app.staticTexts.matching(identifier: "onboarding.title")
            .matching(NSPredicate(format: "label == %@", "集めて、ホーム画面にも飾れる")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 10)); next.tap()
        let city = app.buttons["onboarding.city"]
        XCTAssertTrue(city.waitForExistence(timeout: 10)); city.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("上越")
        let result = app.buttons["citySearch.result.6825489"]
        XCTAssertTrue(result.waitForExistence(timeout: 20)); result.tap()
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 45))
        XCTAssertTrue(header.label.contains("上越市"), header.label)
        capture(app, "selected-city-before-relaunch")
        app.terminate()
        app.launch()
        XCTAssertTrue(header.waitForExistence(timeout: 45))
        XCTAssertTrue(header.label.contains("上越市"), header.label)
        XCTAssertFalse(app.buttons["onboarding.next"].exists)
        capture(app, "selected-city-after-relaunch")
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
