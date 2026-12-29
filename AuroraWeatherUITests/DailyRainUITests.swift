import XCTest

@MainActor final class DailyRainUITests: XCTestCase {
    func testDailyRainJapanese() throws { try checkDaily("ja") }

    func testDailyRainEnglish() throws { try checkDaily("en") }
    func testDailyRainLargeType() throws { try checkDaily("ja", maximum: true) }

    private func checkDaily(_ language: String, maximum: Bool = false) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQADailyRain", "-SoradamaQANightSky",
                               "-SoradamaQAWinterWeather", "rain", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        defer { app.terminate() }
        let page = app.scrollViews["weather.content"]
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        let row = app.descendants(matching: .any)["weather.daily.row.1"]
        for _ in 0..<30 {
            if row.isHittable { break }
            page.swipeUp()
        }
        XCTAssertTrue(row.isHittable)
        let top = page.frame.intersection(app.frame).minY + (maximum ? 65 : 105)
        for _ in 0..<6 {
            let offset = row.frame.minY - top
            if abs(offset) < 14 { break }
            let center = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 0, dy: -max(-255, min(255, offset)))),
                         withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "daily-\(language)\(maximum ? "-max" : "")-\(name)"
            shot.lifetime = .keepAlways
            add(shot)
        }
        capture("list")
        let japanese = language == "ja"
        XCTAssertTrue(row.label.contains(japanese ? "朝に霧雨" : "Morning drizzle"), row.label)
        XCTAssertTrue(row.label.contains("0.9 mm"), row.label)
        XCTAssertFalse(row.label.contains("92%"), row.label)
        let following = app.buttons["weather.daily.row.2"]
        XCTAssertTrue(following.label.contains(japanese ? "夕方から雨" : "Rain from late afternoon"), following.label)
        XCTAssertTrue(following.label.contains("12 mm"), following.label)
        XCTAssertTrue(app.buttons["weather.daily.row.3"].label.contains("24 mm"))
        XCTAssertTrue(app.buttons["weather.daily.row.9"].label.contains(japanese ? "0〜23時" : "0:00–23:00"))
        XCTAssertTrue(row.isHittable)
        row.tap()
        let chance = app.descendants(matching: .any)["weather.daily.maximum"]
        XCTAssertTrue(chance.waitForExistence(timeout: 6))
        XCTAssertTrue(chance.label.contains("92%"), chance.label)
        let total = app.descendants(matching: .any)["weather.daily.total"]
        XCTAssertTrue(total.label.contains("0.9 mm"), total.label)
        let morning = app.descendants(matching: .any)["weather.daily.period.2"]
        XCTAssertTrue(morning.label.contains("92%") && morning.label.contains("0.9 mm"), morning.label)
        XCTAssertTrue(app.descendants(matching: .any)["weather.daily.period.7"].exists)
        capture("detail")
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
        app.buttons["weather.daily.close"].tap()
        XCTAssertTrue(chance.waitForNonExistence(timeout: 5))
        let restored = NSPredicate { _, _ in row.isHittable }
        let back = XCTNSPredicateExpectation(predicate: restored, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 4), .completed)
        capture("return")
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }
}
