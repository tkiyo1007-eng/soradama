import XCTest

/// 本体のレーダー操作を言語・文字サイズごとに確認する専用Simulator QA。
@MainActor
final class RadarLargeTextTests: XCTestCase {
    func testJapaneseMaximum() throws { try exercise(language: "ja") }
    func testEnglishMaximum() throws { try exercise(language: "en") }

    private func exercise(language: String) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_RADAR_LARGE_QA"] == "1", "専用Simulatorのみ")
        continueAfterFailure = false
        let en = language == "en"
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", en ? "en_US" : "ja_JP", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        defer { app.terminate() }
        let scroll = app.descendants(matching: .any).matching(identifier: "weather.content").firstMatch
        let radar = app.buttons[en ? "Open rain radar" : "雨雲レーダーを開く"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 30))
        for _ in 0..<12 {
            if radar.exists && scroll.frame.contains(radar.frame) && radar.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(scroll.frame.contains(radar.frame), "レーダーカード全体を表示できない")
        radar.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.25)).tap()
        let map = app.maps.firstMatch
        let slider = app.sliders.firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 30))
        XCTAssertTrue(slider.waitForExistence(timeout: 60))
        let source = app.buttons[en ? "Source: Japan Meteorological Agency, High-resolution Precipitation Nowcasts" : "出典: 気象庁 高解像度降水ナウキャスト"]
        let play = app.buttons[en ? "Play" : "再生"]
        let close = app.buttons[en ? "Close" : "閉じる"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        if !slider.isHittable {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.85))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.25))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        XCTAssertTrue(play.exists && play.isHittable)
        XCTAssertTrue(close.exists && close.isHittable)
        XCTAssertTrue(slider.isHittable)
        let original = String(describing: slider.value ?? "")
        XCTAssertFalse(original.isEmpty)
        slider.adjust(toNormalizedSliderPosition: 1.0)
        let selected = String(describing: slider.value ?? "")
        XCTAssertNotEqual(original, selected, "スライダーで時刻が変わらない")
        XCTAssertTrue(selected.contains(en ? "Forecast" : "予測"), selected)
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
