import XCTest

/// 空の専用Simulatorでのみ実行。公開都市を登録し、実際の天気を取得する。
@MainActor final class WeatherFooterDateTests: XCTestCase {
    /// 初回取得に失敗した専用Simulatorで、利用者の再試行操作を確認する。
    func testRetryAfterInitialWeatherFailure() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_WEATHER_RETRY_QA"] == "1", "専用Simulatorのみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); defer { app.terminate() }
        if app.otherElements["weather.header"].waitForExistence(timeout: 25) {
            throw XCTSkip("再起動時に取得できたため、再試行の操作は確認していない")
        }
        let retry = app.buttons["weather.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 60))
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 60))
    }

    func testNotificationSettingsJapaneseStandard() throws { try inspectNotificationSettings(language: "ja", maximum: false) }
    func testNotificationSettingsJapaneseMaximum() throws { try inspectNotificationSettings(language: "ja", maximum: true) }
    func testNotificationSettingsEnglishStandard() throws { try inspectNotificationSettings(language: "en", maximum: false) }
    func testNotificationSettingsEnglishMaximum() throws { try inspectNotificationSettings(language: "en", maximum: true) }

    private func inspectNotificationSettings(language: String, maximum: Bool) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_NOTIFICATION_SETTINGS_QA"] == "1", "専用Simulatorのみ")
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        let settings = app.buttons[language == "ja" ? "設定" : "Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 30)); settings.tap()
        let rain = app.switches[language == "ja" ? "雨が近づいたら通知" : "Notify me before rain"].firstMatch
        for _ in 0..<30 {
            if rain.exists && rain.isHittable { break }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.55))
            from.press(forDuration: 0.05, thenDragTo: to)
        }
        XCTAssertTrue(rain.exists && rain.isHittable)
        let footer = app.staticTexts["settings.notification.description"]
        for _ in 0..<25 {
            if footer.exists && footer.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(footer.exists && footer.isHittable)
        let expected = language == "ja" ? "降水確率50%以上の時間帯の約30分前" : "30 minutes before a period with a 50% or higher chance"
        XCTAssertTrue(footer.label.contains(expected), footer.label)
        let conditions = language == "ja" ? "時刻は端末の状態に左右されます" : "Background updates depend on your device's conditions"
        XCTAssertTrue(footer.label.contains(conditions), footer.label)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "notification-settings-\(language)-\(maximum ? "maximum" : "standard")"
        screenshot.lifetime = .keepAlways; add(screenshot)
        if maximum {
            for step in 1...2 {
                app.swipeUp()
                let detail = XCTAttachment(screenshot: app.screenshot())
                detail.name = "notification-settings-\(language)-maximum-scroll-\(step)"
                detail.lifetime = .keepAlways; add(detail)
            }
        }
    }

    func testPrepareCityForWeatherAudit() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_AUDIT_SETUP_QA"] == "1", "専用Simulatorのみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        defer { app.terminate() }
        let next = app.buttons["onboarding.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 30)); next.tap()
        let second = app.staticTexts.matching(identifier: "onboarding.title")
            .matching(NSPredicate(format: "label == %@", "集めて、ホーム画面にも飾れる")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 15)); next.tap()
        let city = app.buttons["onboarding.city"]
        XCTAssertTrue(city.waitForExistence(timeout: 15)); city.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 15)); search.tap(); search.typeText("上越")
        let result = app.buttons["citySearch.result.6825489"]
        XCTAssertTrue(result.waitForExistence(timeout: 25)); result.tap()
        XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 60))
    }

    func testFooterDateInJapaneseAndEnglish() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_FOOTER_DATE_QA"] == "1", "専用Simulatorのみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        let next = app.buttons["onboarding.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 30)); next.tap()
        let second = app.staticTexts.matching(identifier: "onboarding.title")
            .matching(NSPredicate(format: "label == %@", "集めて、ホーム画面にも飾れる")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 15)); next.tap()
        let city = app.buttons["onboarding.city"]
        XCTAssertTrue(city.waitForExistence(timeout: 15)); city.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 15)); search.tap(); search.typeText("上越")
        let result = app.buttons["citySearch.result.6825489"]
        XCTAssertTrue(result.waitForExistence(timeout: 25)); result.tap()
        let headerReady = app.otherElements["weather.header"].waitForExistence(timeout: 60)
        if !headerReady {
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.name = "weather-unavailable"; capture.lifetime = .keepAlways; add(capture)
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "weather-unavailable-hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        }
        XCTAssertTrue(headerReady, "天気画面を60秒以内に表示できませんでした")
        app.terminate()

        for (language, locale, maximum) in [("ja", "ja_JP", false), ("ja", "ja_JP", true), ("en", "en_US", false), ("en", "en_US", true)] {
            app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", locale]
            if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
            app.launch()
            XCTAssertTrue(app.scrollViews["weather.content"].waitForExistence(timeout: 60))
            let stamp = app.staticTexts["weather.footer.dataTimeStamp"]
            for _ in 0..<24 {
                if stamp.exists && app.frame.insetBy(dx: 0, dy: 35).contains(stamp.frame) { break }
                app.swipeUp()
            }
            XCTAssertTrue(stamp.exists, "フッターの日時が見つからない: \(language)")
            XCTAssertTrue(app.frame.insetBy(dx: 0, dy: 35).contains(stamp.frame), "日時が画面内に収まらない: \(stamp.frame)")
            XCTAssertTrue(stamp.label.range(of: #"20\d{2}"#, options: .regularExpression) != nil, stamp.label)
            XCTAssertTrue(stamp.label.contains(language == "ja" ? "天気の対象日時" : "Weather data time"), stamp.label)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "footer-\(language)-\(maximum ? "maximum" : "standard")"
            attachment.lifetime = .keepAlways
            add(attachment)
            if maximum {
                let start = app.staticTexts["weather.chart.start"]
                let end = app.staticTexts["weather.chart.end"]
                let content = app.scrollViews["weather.content"]
                for _ in 0..<20 {
                    if start.exists && end.exists && app.frame.insetBy(dx: 0, dy: 50).contains(start.frame) && app.frame.insetBy(dx: 0, dy: 50).contains(end.frame) { break }
                    // 画面中央の空玉カードなどはタップ可能なので、スクロール領域の端から操作する。
                    let from = content.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.3))
                    let to = content.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.75))
                    from.press(forDuration: 0.05, thenDragTo: to)
                }
                if !start.exists || !end.exists || !app.frame.insetBy(dx: 0, dy: 50).contains(start.frame) || !app.frame.insetBy(dx: 0, dy: 50).contains(end.frame) {
                    let failureShot = XCTAttachment(screenshot: app.screenshot())
                    failureShot.name = "chart-position-failure-\(language)"; failureShot.lifetime = .keepAlways; add(failureShot)
                    let hierarchy = XCTAttachment(string: app.debugDescription)
                    hierarchy.name = "chart-hierarchy-failure-\(language)"; hierarchy.lifetime = .keepAlways; add(hierarchy)
                }
                XCTAssertTrue(start.exists && end.exists, "気温グラフの範囲が表示されない")
                XCTAssertTrue(app.frame.insetBy(dx: 0, dy: 50).contains(start.frame))
                XCTAssertTrue(app.frame.insetBy(dx: 0, dy: 50).contains(end.frame))
                XCTAssertTrue(start.label.contains(language == "ja" ? "開始" : "Start"), start.label)
                XCTAssertTrue(end.label.contains(language == "ja" ? "終了" : "End"), end.label)
                let chart = XCTAttachment(screenshot: app.screenshot())
                chart.name = "chart-\(language)-maximum"; chart.lifetime = .keepAlways; add(chart)
            }
            app.terminate()
        }
    }
}
