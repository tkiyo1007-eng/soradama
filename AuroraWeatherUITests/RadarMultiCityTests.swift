import XCTest

/// 公開都市2地点を使う本体統合QA。テストデータ専用Simulatorでのみ実行。
@MainActor
final class RadarMultiCityTests: XCTestCase {
    func testRadarFollowsSelectedCity() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_RADAR_MULTICITY"] == "1", "専用Simulatorのみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        defer { app.terminate() }
        let header = app.otherElements.matching(identifier: "weather.header").firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 30))
        XCTAssertTrue(header.label.contains("上越市"), "専用Simulatorの初期地点が異なる")
        try openRadar(app, label: "joetsu-before")
        try selectCity(app, query: "札幌", id: "2128295", name: "札幌市")
        try openRadar(app, label: "sapporo")
        try selectCity(app, query: "上越", id: "6825489", name: "上越市")
        try openRadar(app, label: "joetsu-after")
        XCTAssertTrue(header.label.contains("上越市"))
    }

    func testSavedCitiesRemainAfterRelaunch() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_RADAR_MULTICITY"] == "1", "専用Simulatorのみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        defer { app.terminate() }
        let header = app.otherElements.matching(identifier: "weather.header").firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 30))
        XCTAssertTrue(header.label.contains("上越市"))
        let search = app.buttons["都市を検索"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        XCTAssertTrue(app.staticTexts["マイシティ"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["上越市"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["札幌市"].firstMatch.exists)
        capture(app, "saved-cities-after-relaunch")
        let close = app.descendants(matching: .any).matching(identifier: "citySearch.close").firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10))
        XCTAssertTrue(header.label.contains("上越市"))
    }

    private func selectCity(_ app: XCUIApplication, query: String, id: String, name: String) throws {
        let search = app.buttons["都市を検索"]
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(query)
        let result = app.buttons["citySearch.result.\(id)"]
        XCTAssertTrue(result.waitForExistence(timeout: 20))
        result.tap()
        let browse = app.buttons["この都市の天気を見る"]
        XCTAssertTrue(browse.waitForExistence(timeout: 10))
        browse.tap()
        let header = app.otherElements.matching(identifier: "weather.header").matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 30), "選択都市の天気を取得できない")
        capture(app, "header-\(id)")
    }

    private func openRadar(_ app: XCUIApplication, label: String) throws {
        let scroll = app.descendants(matching: .any).matching(identifier: "weather.content").firstMatch
        let radar = app.buttons["雨雲レーダーを開く"].firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 20))
        for _ in 0..<8 {
            if radar.exists && scroll.frame.contains(radar.frame) && radar.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(scroll.frame.contains(radar.frame))
        XCTAssertTrue(radar.isHittable)
        radar.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.25)).tap()
        let map = app.maps.firstMatch
        let slider = app.sliders.firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 30))
        XCTAssertTrue(slider.waitForExistence(timeout: 60))
        sleep(45)
        XCTAssertFalse(app.staticTexts["radar.tile.warning"].exists)
        capture(app, "radar-\(label)")
        let close = app.buttons["閉じる"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 10))
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
