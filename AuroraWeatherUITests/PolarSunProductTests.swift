import XCTest

/// 実通信を伴う公開地点の確認。空の専用Simulatorのみで使う。
@MainActor final class PolarSunProductTests: XCTestCase {
    func testJapaneseStandard() throws { try inspect(language: "ja", maximum: false) }
    func testEnglishMaximum() throws { try inspect(language: "en", maximum: true) }

    private func inspect(language: String, maximum: Bool) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_POLAR_PRODUCT"] == "1", "専用Simulatorのみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US", "-SoradamaQASeasonalDate", "2026-09-20"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        defer { app.terminate() }
        let next = app.buttons["onboarding.next"]
        if next.waitForExistence(timeout: 8) {
            next.tap(); next.tap()
            let city = app.buttons["onboarding.city"]
            XCTAssertTrue(city.waitForExistence(timeout: 10)); city.tap()
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10)); field.tap(); field.typeText("Longyearbyen")
            let result = app.buttons["citySearch.result.2729907"]
            XCTAssertTrue(result.waitForExistence(timeout: 25)); result.tap()
        }
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 45))
        XCTAssertTrue(header.label.localizedCaseInsensitiveContains("Longyearbyen"), header.label)
        let content = app.descendants(matching: .any).matching(identifier: "weather.content").firstMatch
        let details = app.descendants(matching: .any).matching(identifier: "weather.details").firstMatch
        XCTAssertTrue(content.waitForExistence(timeout: 15))
        let prefix = language == "ja" ? "日の出・日の入り" : "Sunrise & sunset"
        let label = app.otherElements.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        if maximum {
            XCTAssertTrue(app.revealWeatherDetail(label, scrolling: content), label.debugDescription)
        } else {
            XCTAssertTrue(app.revealWeatherDetail(details, scrolling: content), details.debugDescription)
            for _ in 0..<12 {
                if label.exists && details.frame.contains(label.frame) { break }
                details.swipeLeft()
            }
            XCTAssertTrue(label.exists && details.frame.contains(label.frame), label.debugDescription)
        }
        XCTAssertTrue(label.label.contains(language == "ja" ? "データなし" : "No data"), label.label)
        let frames = XCTAttachment(string: "app=\(app.frame) label=\(label.frame)")
        frames.name = "polar-product-frames-\(language)"
        frames.lifetime = .keepAlways
        add(frames)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "polar-product-\(language)-\(maximum ? "max" : "standard")"
        attachment.lifetime = .keepAlways
        add(attachment)
        if maximum && language == "en" {
            let heading = app.staticTexts["Temperature trend"]
            XCTAssertTrue(heading.waitForExistence(timeout: 10))
            for _ in 0..<8 {
                if app.frame.insetBy(dx: 10, dy: 80).contains(heading.frame) { break }
                let start = content.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
                let end = content.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.52))
                start.press(forDuration: 0.05, thenDragTo: end)
            }
            XCTAssertTrue(app.frame.insetBy(dx: 10, dy: 80).contains(heading.frame))
            let chart = XCTAttachment(screenshot: app.screenshot())
            chart.name = "temperature-heading-en-max"
            chart.lifetime = .keepAlways
            add(chart)
        }
    }
}

@MainActor extension XCUIApplication {
    /// Bring the detail into the viewport below the fixed weather toolbar.
    func revealWeatherDetail(_ element: XCUIElement, scrolling page: XCUIElement, alsoShowing sibling: XCUIElement? = nil) -> Bool {
        let viewport = frame.insetBy(dx: 0, dy: 80)
        for _ in 0..<36 {
            guard element.exists else {
                page.swipeUp()
                continue
            }
            let bounds = sibling.flatMap { $0.exists ? $0.frame.union(element.frame) : nil } ?? element.frame
            if viewport.contains(bounds), element.isHittable { return true }
            if bounds.midY > viewport.midY {
                page.swipeUp(velocity: .slow)
            } else {
                page.swipeDown(velocity: .slow)
            }
        }
        return false
    }
}
