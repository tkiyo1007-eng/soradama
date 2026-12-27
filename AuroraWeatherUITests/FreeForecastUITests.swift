import XCTest

@MainActor
final class FreeForecastUITests: XCTestCase {
    private func open(english: Bool = false, large: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAOuting", "-SoradamaQAFree",
                               "-AppleLanguages", english ? "(en)" : "(ja)", "-AppleLocale", english ? "en_US" : "ja_JP"]
        if english { app.launchArguments += ["-SoradamaQAFahrenheit", "-SoradamaQACompactWidth"] }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 12), element.description)
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 6), element.description)
        element.tap()
    }

    func testComparison() throws {
        let app = open()
        defer { app.terminate() }
        tap(app.buttons["都市を検索"])
        let compare = app.buttons["citySearch.compare"]
        XCTAssertTrue(compare.waitForExistence(timeout: 10))
        capture(app, "cities")
        tap(compare)
        let delta = app.staticTexts["compare.difference"]
        XCTAssertTrue(delta.waitForExistence(timeout: 8))
        XCTAssertTrue(delta.label.contains("12"), delta.label)
        capture(app, "comparison")
        tap(app.buttons["compare.next"])
        XCTAssertTrue(app.buttons["compare.prev"].isEnabled)
        tap(app.buttons["compare.right"])
        tap(app.buttons["松本市"].firstMatch)
        XCTAssertTrue(delta.label.contains("4"), delta.label)
        capture(app, "changed-city")
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }

    func testGuideAndPreview() throws {
        let app = open()
        defer { app.terminate() }
        let guide = app.buttons["weather.widgetGuide.open"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 12))
        let page = app.scrollViews["weather.content"].firstMatch
        if !guide.isHittable {
            let point = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            point.press(forDuration: 0.1, thenDragTo: point.withOffset(CGVector(dx: 0, dy: -260)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        capture(app, "home")
        tap(guide)
        let widget = app.descendants(matching: .any)["commute.preview"].firstMatch
        XCTAssertTrue(widget.waitForExistence(timeout: 8))
        XCTAssertTrue(widget.label.contains("80%"), widget.label)
        capture(app, "standard")
        tap(app.buttons["commute.theme.autumn"])
        tap(app.buttons["commute.first"])
        tap(app.buttons["commute.hour.7"])
        XCTAssertTrue(widget.label.contains("7時"), widget.label)
        capture(app, "autumn")
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
        tap(app.buttons["commute.close"])
        XCTAssertTrue(widget.waitForNonExistence(timeout: 8))
        XCTAssertFalse(guide.exists)
        tap(app.buttons["設定"])
        tap(app.buttons["settings.commute"])
        XCTAssertTrue(widget.waitForExistence(timeout: 8))
        XCTAssertTrue(widget.label.contains("7時"), widget.label)
        XCTAssertTrue(app.buttons["commute.theme.autumn"].isSelected)
        tap(app.buttons["commute.theme.winter"])
        capture(app, "winter")
    }

    func testDismissAndEnglish() throws {
        let app = open(english: true)
        defer { app.terminate() }
        let close = app.buttons["weather.widgetGuide.dismiss"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 12))
        if !close.isHittable { app.scrollViews["weather.content"].firstMatch.swipeUp() }
        tap(close)
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        tap(app.buttons["Settings"])
        tap(app.buttons["settings.commute"])
        tap(app.buttons["commute.theme.summer"])
        let widget = app.descendants(matching: .any)["commute.preview"].firstMatch
        XCTAssertTrue(widget.label.contains("50°"), widget.label)
        XCTAssertTrue(app.staticTexts["commute.guide"].label.contains("Home Screen"))
        capture(app, "english")
    }

    func testLargeText() throws {
        let app = open(large: true)
        defer { app.terminate() }
        tap(app.buttons["設定"])
        tap(app.buttons["settings.commute"])
        XCTAssertTrue(app.descendants(matching: .any)["commute.preview"].firstMatch.waitForExistence(timeout: 8))
        capture(app, "large")
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }
}
