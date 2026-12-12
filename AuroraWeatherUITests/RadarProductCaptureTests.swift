import XCTest

/// 本体の初回案内から公開都市を選び、レーダー画面を撮影する専用QA。
/// テストデータだけを扱う新規Simulatorでのみ実行する。
@MainActor
final class RadarProductCaptureTests: XCTestCase {
    /// Uses the in-memory presentation fixture; only public radar and map data are requested.
    func testCaptureRadarFromIsolatedPresentation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_SYNTHETIC_RADAR_CAPTURE"] == "1", "明示した撮影時のみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        let english = ProcessInfo.processInfo.environment["SORADAMA_RADAR_ARTWORK_EN"] == "1"
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", english ? "(en)" : "(ja)", "-AppleLocale", english ? "en_US" : "ja_JP"]
        if ProcessInfo.processInfo.environment["SORADAMA_RADAR_ARTWORK"] == "1" {
            app.launchArguments.append("-SoradamaQARadarArtwork")
        }
        app.launch(); defer { app.terminate() }
        if ProcessInfo.processInfo.environment["SORADAMA_RADAR_ARTWORK"] == "1" {
            XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 30))
            XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 60))
            XCTAssertTrue(app.buttons[english ? "Source: Japan Meteorological Agency, High-resolution Precipitation Nowcasts" : "出典: 気象庁 高解像度降水ナウキャスト"].exists)
            sleep(20)
            XCTAssertFalse(app.staticTexts["radar.tile.warning"].exists)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = english ? "radar-store-artwork-candidate-en" : "radar-store-artwork-candidate"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            return
        }
        let scroll = app.scrollViews["weather.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 20))
        let radar = app.buttons["雨雲レーダーを開く"]
        for _ in 0..<12 {
            if radar.exists && radar.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(radar.exists && radar.isHittable)
        radar.tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["出典: 気象庁 高解像度降水ナウキャスト"].exists)
        sleep(20)
        XCTAssertFalse(app.staticTexts["radar.tile.warning"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "isolated-product-radar"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testCaptureFromProduct() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_RADAR_PRODUCT_CAPTURE"] == "1", "専用Simulatorの撮影時のみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        defer { app.terminate() }

        let next = app.buttons["onboarding.next"]
        if next.waitForExistence(timeout: 8) {
            next.tap()
            let second = app.staticTexts.matching(identifier: "onboarding.title")
                .matching(NSPredicate(format: "label == %@", "集めて、ホーム画面にも飾れる")).firstMatch
            XCTAssertTrue(second.waitForExistence(timeout: 10))
            next.tap()
            let city = app.buttons["onboarding.city"]
            XCTAssertTrue(city.waitForExistence(timeout: 10))
            city.tap()
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            field.tap()
            field.typeText("上越")
            let result = app.buttons["citySearch.result.6825489"]
            XCTAssertTrue(result.waitForExistence(timeout: 15))
            result.tap()
        }
        XCTAssertTrue(app.buttons["設定"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.descendants(matching: .any)["weather.todayOrb"].waitForExistence(timeout: 30))
        let celebration = app.buttons["空玉を見る"]
        if celebration.waitForExistence(timeout: 3) {
            celebration.tap()
            let close = app.buttons["orb.collection.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 10))
        }

        let scroll = app.descendants(matching: .any)["weather.content"]
        let radar = app.buttons["雨雲レーダーを開く"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        for _ in 0..<8 {
            if radar.exists && scroll.frame.contains(radar.frame) && radar.isHittable { break }
            scroll.swipeUp()
        }
        XCTAssertTrue(scroll.frame.contains(radar.frame), "レーダーボタン全体が画面内にない")
        XCTAssertTrue(radar.isHittable)
        let before = XCTAttachment(screenshot: app.screenshot())
        before.name = "before-radar-tap"
        before.lifetime = .keepAlways
        add(before)
        // 目視位置でのタップも診断し、XCTestの要素タップと区別する。
        radar.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.25)).tap()
        sleep(3)
        let after = XCTAttachment(screenshot: app.screenshot())
        after.name = "after-radar-tap"
        after.lifetime = .keepAlways
        add(after)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "after-radar-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        let map = app.maps.firstMatch
        let slider = app.sliders.firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 30))
        XCTAssertTrue(slider.waitForExistence(timeout: 60))
        sleep(45)
        XCTAssertFalse(app.staticTexts["radar.tile.warning"].exists)
        XCTAssertTrue(app.staticTexts["実況"].exists)
        XCTAssertTrue(app.buttons["出典: 気象庁 高解像度降水ナウキャスト"].exists)
        XCTAssertTrue(slider.isHittable)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "product-radar-store-candidate"
        shot.lifetime = .keepAlways
        add(shot)

        // 地図表示を実際に少し動かし、権利表記と地名が重ならない候補も撮る。
        let panStart = map.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        let panEnd = map.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.38))
        panStart.press(forDuration: 0.1, thenDragTo: panEnd)
        sleep(20)
        XCTAssertFalse(app.staticTexts["radar.tile.warning"].exists)
        let panned = XCTAttachment(screenshot: app.screenshot())
        panned.name = "product-radar-panned"
        panned.lifetime = .keepAlways
        add(panned)

        // 共通シートへ移した後、閉じる・再表示と他のシートへの遷移も確認する。
        let close = app.buttons["閉じる"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 10))
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertTrue(header.label.contains("上越市"))
        XCTAssertTrue(radar.isHittable)
        radar.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.25)).tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 30))
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(slider.waitForNonExistence(timeout: 10))
        let search = app.buttons["都市を検索"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
        let searchClose = app.descendants(matching: .any).matching(identifier: "citySearch.close").firstMatch
        XCTAssertTrue(searchClose.waitForExistence(timeout: 10))
        searchClose.tap()
        XCTAssertTrue(searchClose.waitForNonExistence(timeout: 10))
        XCTAssertTrue(header.label.contains("上越市"))
    }
}
