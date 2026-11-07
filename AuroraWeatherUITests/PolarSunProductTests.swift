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
        for _ in 0..<20 {
            if details.exists && app.frame.insetBy(dx: 0, dy: 80).intersects(details.frame) { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(details.exists && app.frame.intersects(details.frame))
        // カードの一部が画面下端に触れただけでは文言を確認できない。
        for _ in 0..<8 {
            let safe = app.frame.insetBy(dx: 0, dy: 80)
            if safe.contains(details.frame) { break }
            let moveDown = details.frame.minY < safe.minY
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: moveDown ? 0.45 : 0.70))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: moveDown ? 0.63 : 0.52))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(app.frame.insetBy(dx: 0, dy: 80).contains(details.frame))
        let prefix = language == "ja" ? "日の出・日の入り" : "Sunrise & sunset"
        let label = app.otherElements.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        for _ in 0..<12 {
            if label.exists && app.frame.insetBy(dx: 10, dy: 80).intersects(label.frame) { break }
            let visible = details.frame.intersection(app.frame.insetBy(dx: 10, dy: 80))
            XCTAssertFalse(visible.isNull || visible.isEmpty)
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.maxX - 30, dy: visible.midY))
            let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.minX + 30, dy: visible.midY))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(label.waitForExistence(timeout: 10))
        XCTAssertTrue(app.frame.insetBy(dx: 10, dy: 80).contains(label.frame))
        XCTAssertTrue(label.label.contains(language == "ja" ? "データなし" : "No data"), label.label)
        let frames = XCTAttachment(string: "app=\(app.frame) details=\(details.frame) label=\(label.frame)")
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
