import XCTest

/// 本体のレーダー操作を言語・文字サイズごとに確認する専用Simulator QA。
@MainActor
final class RadarLargeTextTests: XCTestCase {
    func testJapaneseMaximum() throws { try exercise(language: "ja") }
    func testEnglishMaximum() throws { try exercise(language: "en") }
    func testJapaneseStandard() throws { try exercise(language: "ja", maximum: false) }
    func testEnglishStandard() throws { try exercise(language: "en", maximum: false) }
    func testJapaneseOutsideCoverage() throws { try exerciseOutsideCoverage(language: "ja") }
    func testEnglishOutsideCoverage() throws { try exerciseOutsideCoverage(language: "en") }
    func testJapaneseFailureRecovery() throws { try exerciseFailureRecovery(language: "ja") }
    func testEnglishFailureRecovery() throws { try exerciseFailureRecovery(language: "en") }
    func testJapaneseForecastOnlyRecovery() throws { try exerciseFailureRecovery(language: "ja", forecastOnly: true) }
    func testEnglishForecastOnlyRecovery() throws { try exerciseFailureRecovery(language: "en", forecastOnly: true) }

    private func exerciseFailureRecovery(language: String, forecastOnly: Bool = false) throws {
        continueAfterFailure = false
        let english = language == "en"
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQARadarRecovery", "-AppleLanguages", "(\(language))", "-AppleLocale", english ? "en_US" : "ja_JP", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        if forecastOnly { app.launchArguments.append("-SoradamaQARadarForecastOnly") }
        app.launch()
        defer { app.terminate() }
        let failure = app.staticTexts[english ? "Couldn't load the radar" : "レーダーデータを取得できませんでした"]
        let retry = app.buttons[english ? "Try again" : "再試行"]
        let heading = app.staticTexts["radar.selectedPlace"]
        XCTAssertTrue(heading.waitForExistence(timeout: 15))
        XCTAssertEqual(heading.label, english ? "Selected location: North Shore Weather Observatory" : "選択地点：North Shore Weather Observatory")
        XCTAssertTrue(app.frame.contains(heading.frame), heading.debugDescription)
        XCTAssertTrue(failure.waitForExistence(timeout: 30))
        for _ in 0..<8 where !retry.isHittable {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.85))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(retry.isHittable)
        XCTAssertFalse(app.sliders.firstMatch.exists)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
        retry.tap()
        let partialText = forecastOnly ? (english ? "Couldn't load observed rain clouds" : "雨雲の実況を取得できませんでした") : (english ? "Couldn't load the rain cloud forecast" : "雨雲の予測を取得できませんでした")
        let partial = app.staticTexts[partialText]
        XCTAssertTrue(partial.waitForExistence(timeout: 15))
        XCTAssertFalse(failure.exists)
        XCTAssertTrue(retry.exists)
        XCTAssertFalse(app.sliders.firstMatch.exists)
        XCTAssertTrue(app.staticTexts["radar.frame.date"].exists)
        XCTAssertTrue(app.staticTexts[forecastOnly ? (english ? "Forecast" : "予測") : (english ? "Observed" : "実況")].exists)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
        for _ in 0..<8 where !retry.isHittable {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.85))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        XCTAssertFalse(partial.exists)
        XCTAssertFalse(app.staticTexts["radar.frame.date"].exists)
        XCTAssertFalse(app.sliders.firstMatch.exists)
        for _ in 0..<8 where !retry.isHittable {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.85))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        let slider = app.sliders.firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 15))
        XCTAssertFalse(partial.exists)
        XCTAssertFalse(failure.exists)
        XCTAssertFalse(retry.exists)
        let visibleBounds = app.scrollViews.containing(.slider, identifier: nil).firstMatch.frame.intersection(app.frame)
        for _ in 0..<8 {
            if visibleBounds.contains(slider.frame) && slider.isHittable { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.85))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(visibleBounds.contains(slider.frame), "スライダー全体が画面内にない: \(slider.frame)")
        slider.adjust(toNormalizedSliderPosition: 1)
        let expectedKind = english ? "Forecast" : "予測"
        let valueUpdated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", expectedKind), object: slider)
        XCTAssertEqual(XCTWaiter.wait(for: [valueUpdated], timeout: 5), .completed, "時刻選択後の値: \(String(describing: slider.value))")
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }

    private func exerciseOutsideCoverage(language: String) throws {
        continueAfterFailure = false
        let english = language == "en"
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQARadarOutsideCoverage", "-AppleLanguages", "(\(language))", "-AppleLocale", english ? "en_US" : "ja_JP", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        defer { app.terminate() }
        let scroll = app.descendants(matching: .any)["weather.content"].firstMatch
        let radar = app.buttons[english ? "Open rain radar" : "雨雲レーダーを開く"]
        let message = app.staticTexts[english ? "No rain radar for this area" : "この地域の雨雲レーダーはありません"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 30))
        for _ in 0..<30 {
            if message.exists && app.frame.insetBy(dx: 10, dy: 130).contains(CGPoint(x: message.frame.midX, y: message.frame.midY)) { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(message.exists && message.isHittable)
        XCTAssertFalse(radar.exists)
        let explanation = english ? "The radar uses data from the Japan Meteorological Agency,\nso it covers Japan and nearby areas only." : "雨雲レーダーは気象庁のデータを使っているため、\n日本とその周辺だけに対応しています"
        XCTAssertTrue(app.staticTexts[explanation].exists)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }

    private func exercise(language: String, maximum: Bool = true) throws {
        continueAfterFailure = false
        let en = language == "en"
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))", "-AppleLocale", en ? "en_US" : "ja_JP"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        defer { app.terminate() }
        let scroll = app.descendants(matching: .any).matching(identifier: "weather.content").firstMatch
        let radar = app.buttons[en ? "Open rain radar" : "雨雲レーダーを開く"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 30))
        for _ in 0..<30 {
            let visible = scroll.frame.intersection(app.frame.insetBy(dx: 10, dy: 130))
            if radar.exists && visible.contains(CGPoint(x: radar.frame.midX, y: radar.frame.midY)) { break }
            let goDown = !radar.exists || radar.frame.midY > visible.midY
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: goDown ? 0.70 : 0.42))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: goDown ? 0.48 : 0.64))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(app.frame.insetBy(dx: 10, dy: 130).contains(CGPoint(x: radar.frame.midX, y: radar.frame.midY)), "レーダーボタンを表示できない")
        radar.tap()
        let map = app.maps.firstMatch
        let slider = app.sliders.firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 30))
        XCTAssertTrue(slider.waitForExistence(timeout: 60))
        let source = app.buttons[en ? "Source: Japan Meteorological Agency, High-resolution Precipitation Nowcasts" : "出典: 気象庁 高解像度降水ナウキャスト"]
        let play = app.buttons[en ? "Play" : "再生"]
        let close = app.buttons[en ? "Close" : "閉じる"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertTrue(source.isHittable)
        XCTAssertGreaterThanOrEqual(source.frame.height, 44, "出典リンクの操作領域が小さい")
        XCTAssertTrue(app.frame.contains(source.frame), "出典が画面内に収まらない: \(source.frame)")
        capture(app, "radar-\(language)-max-source")
        if ProcessInfo.processInfo.environment["SORADAMA_RADAR_ACCESSIBILITY_AUDIT"] == "1" {
            try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait, .textClipped])
        }
        if ProcessInfo.processInfo.environment["SORADAMA_RADAR_DESCRIPTION_AUDIT"] == "1" {
            try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .textClipped])
        }
        // Check the actual radar viewport; on compact phones a fully tappable slider sits near the bottom.
        let visibleBounds = maximum ? app.scrollViews.containing(.slider, identifier: nil).firstMatch.frame.intersection(app.frame) : app.frame
        for _ in 0..<6 where maximum {
            if visibleBounds.contains(slider.frame) && slider.isHittable { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.85))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(play.exists && play.isHittable)
        XCTAssertTrue(close.exists && close.isHittable)
        XCTAssertTrue(visibleBounds.contains(slider.frame), "slider \(slider.frame) outside viewport \(visibleBounds)")
        XCTAssertTrue(slider.isHittable)
        let original = String(describing: slider.value ?? "")
        XCTAssertFalse(original.isEmpty)
        slider.adjust(toNormalizedSliderPosition: 1.0)
        let selected = String(describing: slider.value ?? "")
        XCTAssertNotEqual(original, selected, "スライダーで時刻が変わらない")
        XCTAssertTrue(selected.contains(en ? "Forecast" : "予測"), selected)
        // adjust() can scroll the focused control after the earlier visibility check.
        // Recheck its entire frame before capturing the result.
        for _ in 0..<6 where maximum {
            if visibleBounds.contains(slider.frame) && visibleBounds.contains(play.frame) { break }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.85))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(visibleBounds.contains(slider.frame), "スライダー全体が画面内にない: \(slider.frame)")
        XCTAssertTrue(visibleBounds.contains(play.frame), "再生ボタン全体が画面内にない: \(play.frame)")
        capture(app, "radar-\(language)-max-forecast")
        play.tap()
        let pause = app.buttons[en ? "Pause" : "一時停止"]
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        pause.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons[en ? "Search cities" : "都市を検索"].waitForExistence(timeout: 10))
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
