import XCTest

/// 実データの時刻切替を画面で記録する。専用Simulatorの明示指定時のみ実行。
@MainActor
final class RadarFrameVisualTests: XCTestCase {
    func testObservedForecastObserved() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_RADAR_FRAME_VISUAL"] == "1", "専用Simulatorのみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        defer { app.terminate() }
        let scroll = app.descendants(matching: .any).matching(identifier: "weather.content").firstMatch
        let radar = app.buttons["雨雲レーダーを開く"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 30))
        for _ in 0..<8 {
            if radar.exists && scroll.frame.contains(radar.frame) && radar.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(scroll.frame.contains(radar.frame))
        radar.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.25)).tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 30))
        let slider = app.sliders.firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 60))
        let start = String(describing: slider.value ?? "")
        XCTAssertTrue(start.contains("実況"), start)
        sleep(45)
        XCTAssertFalse(app.staticTexts["radar.tile.warning"].exists)
        capture(app, "observed-latest")
        slider.adjust(toNormalizedSliderPosition: 1)
        let forecast = String(describing: slider.value ?? "")
        XCTAssertTrue(forecast.contains("予測"), forecast)
        XCTAssertNotEqual(start, forecast)
        sleep(45)
        XCTAssertFalse(app.staticTexts["radar.tile.warning"].exists)
        capture(app, "forecast-last")
        slider.adjust(toNormalizedSliderPosition: 0)
        let earlier = String(describing: slider.value ?? "")
        XCTAssertTrue(earlier.contains("実況"), earlier)
        XCTAssertNotEqual(forecast, earlier)
        sleep(45)
        XCTAssertFalse(app.staticTexts["radar.tile.warning"].exists)
        capture(app, "observed-earliest")
        print("QA_RADAR_VALUES start=\(start) forecast=\(forecast) earlier=\(earlier)")
        app.buttons["閉じる"].firstMatch.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 10))
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
