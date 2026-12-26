import XCTest

@MainActor final class WinterHomeUITests: XCTestCase {
    func testUedaCurrentSnowAndRainOrSnow() {
        for english in [false, true] {
            for (humidity, condition) in [("78", english ? "Snow" : "雪"), ("95", english ? "Rain or snow" : "雨か雪")] {
                let app = launch(kind: "drizzle", date: "2026-12-20", english: english,
                                 extra: ["-SoradamaQAUedaHumidity", humidity])
                defer { app.terminate() }
                let header = app.otherElements["weather.header"]
                let orb = app.descendants(matching: .any)["weather.forecastOrb"]
                XCTAssertTrue(header.waitForExistence(timeout: 12))
                XCTAssertTrue(orb.waitForExistence(timeout: 5))
                let place = english ? "Ueda" : "上田市"
                let separator = english ? ", " : "、"
                XCTAssertTrue(header.label.contains(place + separator + condition + separator), header.label)
                XCTAssertTrue(orb.label.contains(separator + condition + separator), orb.label)
                let now = app.descendants(matching: .any)["weather.hourly.hour.0"]
                let next = app.descendants(matching: .any)["weather.hourly.hour.1"]
                // 正時の予報に現在値を上書きせず、異なるときは「今」と読み上げない。
                let hourlyLabel = english ? "Drizzle" : "霧雨"
                XCTAssertTrue(now.label.contains(hourlyLabel), now.label)
                XCTAssertFalse(now.label.contains(english ? "Current hour" : "現在の時間帯"), now.label)
                XCTAssertTrue(next.label.contains(hourlyLabel), next.label)
                capture(app, "ueda-\(english ? "en" : "ja")-\(humidity)")
            }
        }
    }

    func testWinterScenes() {
        let scenes: [(String, String, String, [String], String?, String)] = [
            ("frost", "clear", "2026-12-01", [], "窓に咲く霜", "晴れ"),
            ("lake", "clear", "2026-12-02", [], "薄氷のプリズム", "晴れ"),
            ("rime", "clear", "2026-12-03", [], "霧氷と窓あかり", "晴れ"),
            ("birches", "clear", "2026-12-04", [], "白樺の木漏れ日", "晴れ"),
            ("cloud-breaks", "partlyCloudy", "2026-12-03", [], nil, "晴れ時々くもり"),
            ("night", "clear", "2026-12-01", ["-SoradamaQANightSky"], nil, "晴れ"),
            ("snow", "snow", "2026-12-02", [], nil, "雪")
        ]
        for (name, kind, date, extra, title, condition) in scenes {
            let app = launch(kind: kind, date: date, extra: extra)
            let low = app.staticTexts["weather.overnightLow"]
            XCTAssertTrue(low.waitForExistence(timeout: 12))
            XCTAssertTrue(low.label.contains("最低") && low.label.contains("°C"), low.label)
            let caption = app.descendants(matching: .any)["weather.winterDayScene"]
            let forecastOrb = app.descendants(matching: .any)["weather.forecastOrb"]
            let record = app.buttons["weather.todayOrb"]
            XCTAssertTrue(record.exists)
            if let title {
                XCTAssertTrue(caption.waitForExistence(timeout: 5))
                XCTAssertFalse(forecastOrb.exists)
                XCTAssertTrue(caption.label.contains("12月の風景") && caption.label.contains(title), caption.label)
                XCTAssertEqual(record.label, "今日の空玉を見る")
                let header = app.otherElements["weather.header"]
                let rain = app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch
                let viewport = app.scrollViews["weather.content"].frame.intersection(app.frame)
                XCTAssertTrue(viewport.contains(header.frame) && viewport.contains(rain.frame))
                XCTAssertLessThanOrEqual(header.frame.maxY, rain.frame.minY + 1)
                XCTAssertLessThan(rain.frame.maxY, caption.frame.minY)
            } else {
                XCTAssertFalse(caption.exists)
                XCTAssertTrue(forecastOrb.label.contains(condition), forecastOrb.label)
                if name == "night" { XCTAssertTrue(forecastOrb.label.contains("夜の空"), forecastOrb.label) }
                XCTAssertTrue(record.label.contains("記録時の時間帯"), record.label)
            }
            capture(app, name)
            if name == "frost" {
                let collection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "空玉コレクションを開く")).firstMatch
                XCTAssertTrue(collection.isHittable)
                collection.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                XCTAssertTrue(app.scrollViews["orb.collection.content"].waitForExistence(timeout: 6))
            } else if name == "lake" {
                assertReadableAfterScrolling(record, in: app)
                capture(app, "record-link")
                record.tap()
                XCTAssertTrue(app.descendants(matching: .any)["orb.detail.date"].waitForExistence(timeout: 6))
                XCTAssertTrue(app.buttons["orb.detail.share"].exists)
            } else if name == "night" {
                assertReadableAfterScrolling(record, in: app)
                capture(app, "night-record")
            }
            app.terminate()
        }
    }

    func testRainAtNightOnHomeWhileTodaysCollectionShowsClear() {
        let app = launch(kind: "rain", extra: ["-SoradamaQANightSky", "-SoradamaQADailyPrecipitation"])
        defer { app.terminate() }
        let forecastOrb = app.descendants(matching: .any)["weather.forecastOrb"]
        XCTAssertTrue(forecastOrb.waitForExistence(timeout: 12))
        XCTAssertTrue(forecastOrb.label.contains("雨") && forecastOrb.label.contains("夜の空"), forecastOrb.label)
        XCTAssertFalse(app.descendants(matching: .any)["weather.winterDayScene"].exists)
        capture(app, "rain-night")

        let record = app.buttons["weather.todayOrb"]
        assertReadableAfterScrolling(record, in: app)
        record.tap()
        XCTAssertTrue(app.descendants(matching: .any)["orb.detail.date"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["上越市・晴れ"].exists)
    }

    func testWinterSceneryWithNoRecordedOrb() {
        let app = launch(kind: "clear", extra: ["-SoradamaQAEmptyDaily"])
        defer { app.terminate() }
        XCTAssertTrue(app.descendants(matching: .any)["weather.winterDayScene"].waitForExistence(timeout: 12))
        let waiting = app.otherElements["orbWaitingCard"]
        XCTAssertTrue(waiting.label.contains("今日の空玉はまだ記録されず"), waiting.label)
        XCTAssertFalse(app.buttons["weather.todayOrb"].exists)
    }

    func testMaximumTypeAndSeasonEnd() {
        let app = launch(kind: "clear", english: true, extra: ["-SoradamaQAFahrenheit", "-SoradamaQARadarOutsideCoverage",
              "-SoradamaQACompactWidth", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let low = app.staticTexts["weather.overnightLow"]
        XCTAssertTrue(low.waitForExistence(timeout: 12))
        let caption = app.descendants(matching: .any)["weather.winterDayScene"]
        XCTAssertTrue(caption.label.contains("Prism on ice"), caption.label)
        assertReadableAfterScrolling(low, in: app)
        XCTAssertTrue(low.label.contains("°F") && low.label.localizedCaseInsensitiveContains("low"), low.label)
        XCTAssertLessThanOrEqual(low.frame.width, 320)
        XCTAssertGreaterThan(low.frame.height, 40)
        capture(app, "en-maximum")
        let record = app.buttons["weather.todayOrb"]
        assertReadableAfterScrolling(record, in: app)
        XCTAssertEqual(record.label, "View today’s orb")
        XCTAssertGreaterThanOrEqual(record.frame.height, 44)
        app.terminate()
        let january = launch(kind: "clear", date: "2027-01-01")
        XCTAssertTrue(january.buttons["weather.choosePlace"].waitForExistence(timeout: 12))
        XCTAssertFalse(january.staticTexts["weather.overnightLow"].exists)
        XCTAssertFalse(january.descendants(matching: .any)["weather.winterDayScene"].exists)
        XCTAssertTrue(january.descendants(matching: .any)["weather.forecastOrb"].label.contains("晴れ"))
        XCTAssertTrue(january.buttons["weather.todayOrb"].label.contains("記録時の時間帯"))
        january.terminate()
    }

    func testJapaneseMaximumTypeKeepsPlaceAndWinterForecastReadable() {
        let scenes = [("01", "窓に咲く霜"), ("02", "薄氷のプリズム"), ("03", "霧氷と窓あかり")]
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let placeHeight = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traits).lineHeight
        let captionHeight = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits).lineHeight
        for (day, title) in scenes {
            let app = launch(kind: "clear", date: "2026-12-" + day, extra: [
                "-SoradamaQACompactWidth", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
            ])
            let place = app.buttons["weather.choosePlace"]
            XCTAssertTrue(place.waitForExistence(timeout: 12))
            XCTAssertTrue(place.label.contains("上越市"), place.label)
            XCTAssertTrue(place.isHittable)
            XCTAssertLessThanOrEqual(place.frame.height, ceil(placeHeight + captionHeight) + 18,
                                     "The short place name and caption should each fit on one line: \(place.frame)")
            let stamp = app.staticTexts["weather.dataTimeStamp"]
            let low = app.staticTexts["weather.overnightLow"]
            let caption = app.descendants(matching: .any)["weather.winterDayScene"]
            XCTAssertTrue(stamp.label.contains("天気の対象日時"), stamp.label)
            XCTAssertTrue(low.label.contains("最低") && low.label.contains("°C"), low.label)
            XCTAssertTrue(caption.label.contains(title), caption.label)
            XCTAssertEqual(low.label.split(separator: "\n").count, 3, low.label)
            XCTAssertLessThanOrEqual(place.frame.maxY, stamp.frame.minY + 1)
            XCTAssertLessThanOrEqual(stamp.frame.maxY, low.frame.minY + 1)
            XCTAssertLessThanOrEqual(low.frame.maxY, caption.frame.minY + 1)
            if day == "01" { capture(app, "ja-maximum-start") }
            assertReadableAfterScrolling(low, in: app)
            if day == "01" { capture(app, "ja-maximum-low") }
            assertReadableAfterScrolling(caption, in: app)
            capture(app, "ja-maximum-" + day)
            if day == "01" {
                let record = app.buttons["weather.todayOrb"]
                assertReadableAfterScrolling(record, in: app)
                XCTAssertEqual(record.label, "今日の空玉を見る")
            }
            app.terminate()
        }
    }

    private func assertReadableAfterScrolling(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews["weather.content"]
        let viewport = scroll.frame.intersection(app.frame).insetBy(dx: 0, dy: 12)
        for _ in 0..<20 {
            let frame = element.frame
            if viewport.contains(frame) { break }
            let below = frame.maxY > viewport.maxY
            let far = below && frame.minY > viewport.maxY
            let startY = below ? 0.75 : 0.45
            let endY = below ? (far ? 0.25 : 0.53) : 0.67
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY))
            let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: endY))
            from.press(forDuration: 0.12, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTAssertTrue(viewport.contains(element.frame) && element.isHittable, "\(element.label) \(element.frame)")
    }

    private func launch(kind: String, date: String = "2026-12-02", english: Bool = false,
                        extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Use the forecast's explicit daylight flag regardless of the simulator's wall clock.
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQANoSunEvents", "-SoradamaQAWinterWeather", kind,
                               "-SoradamaQASeasonalDate", date, "-AppleLanguages", english ? "(en)" : "(ja)",
                               "-AppleLocale", english ? "en_US" : "ja_JP"] + extra
        app.launch()
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "winter-home-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
