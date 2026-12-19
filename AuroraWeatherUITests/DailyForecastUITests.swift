import XCTest

@MainActor
final class DailyForecastUITests: XCTestCase {
    private func launch(_ language: String, flags: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAOuting",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"] + flags
        app.launch()
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testWidgetJapanese() { checkWidget("ja", compact: false) }
    func testWidgetEnglishCompact() { checkWidget("en", compact: true) }

    private func checkWidget(_ language: String, compact: Bool) {
        let app = launch(language, flags: ["-SoradamaQACommuteWidget"] +
                         (compact ? ["-SoradamaQACompactWidth", "-SoradamaQAFahrenheit"] : []))
        defer { app.terminate() }
        let widget = app.descendants(matching: .any)["qa.commuteWidget"]
        XCTAssertTrue(widget.waitForExistence(timeout: 15))
        capture(app, "\(language)-widget")
        for value in [compact ? "50°" : "10°", compact ? "48°" : "9°", "80%", "10%"] {
            XCTAssertTrue(widget.label.contains(value), widget.label)
        }
    }

    func testCompareJapanese() { checkComparison("ja", maximum: false) }
    func testCompareEnglish() { checkComparison("en", maximum: false) }
    func testCompareJapaneseMaximum() { checkComparison("ja", maximum: true) }

    private func checkComparison(_ language: String, maximum: Bool) {
        let app = launch(language, flags: ["-SoradamaQAOrbHistory"] +
                         (maximum ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []))
        defer { app.terminate() }
        let open = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@",
            language == "ja" ? "空玉コレクションを開く" : "Open the sky collection")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let scroll = app.scrollViews["orb.collection.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 12))
        let prefix = language + (maximum ? "-max" : "")
        for day in ["yesterday", "today"] {
            let button = app.buttons["orb.comparison." + day]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            for _ in 0..<12 where !button.isHittable { scroll.swipeUp() }
            XCTAssertTrue(button.isHittable)
            if day == "yesterday" {
                capture(app, prefix + "-collection")
            }
            button.tap()
            let close = app.buttons["orb.detail.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 6))
            capture(app, prefix + "-" + day)
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        }
    }
}
