import XCTest

/// 紹介画像の候補を撮影する。新規の専用 Simulator でのみ実行する。
@MainActor final class WebsiteWeatherCaptureTests: XCTestCase {
    /// All weather and orb data are synthetic, held in memory, and never fetched or saved.
    func testCaptureIsolatedPresentationInJapaneseAndEnglish() {
        continueAfterFailure = false
        for (language, locale) in [("ja", "ja_JP"), ("en", "en_US")] {
            let artwork = ProcessInfo.processInfo.environment["SORADAMA_WEATHER_ARTWORK"] == "1"
            let collectionArtwork = ProcessInfo.processInfo.environment["SORADAMA_COLLECTION_ARTWORK"] == "1"
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
            if artwork { app.launchArguments.append("-SoradamaQAWeatherArtwork") }
            if collectionArtwork { app.launchArguments.append("-SoradamaQACollectionArtwork") }
            app.launch()
            if collectionArtwork {
                XCTAssertTrue(app.buttons["orb.collection.close"].waitForExistence(timeout: 20))
                sleep(2)
                let screenshot = XCTAttachment(screenshot: app.screenshot())
                screenshot.name = "collection-store-artwork-candidate-\(language)"
                screenshot.lifetime = .keepAlways
                add(screenshot)
                app.terminate()
                continue
            }
            XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 20))
            XCTAssertTrue(app.descendants(matching: .any)["weather.todayOrb"].waitForExistence(timeout: 20))
            XCTAssertTrue(app.buttons[language == "ja" ? "都市を検索" : "Search cities"].exists)
            sleep(2)
            if ProcessInfo.processInfo.environment["SORADAMA_NATIVE_PRESENTATION_CAPTURE"] == "1" {
                print("QA_NATIVE_PRESENTATION_READY_\(language)")
                sleep(25) // Allow an explicit, full-resolution simulator screenshot.
            }
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = artwork ? "weather-store-artwork-candidate-\(language)" : "presentation-weather-sample-\(language)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            app.terminate()
        }
    }

    func testCaptureWeatherInJapaneseAndEnglish() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_CAPTURE"] == "1", "専用 Simulator の撮影時のみ")
        continueAfterFailure = false
        let app = XCUIApplication()
        let largeText = ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_MAXIMUM"] == "1"
            ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []
        let previousSunDay = ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_PREVIOUS_SUN"] == "1"
            ? ["-SoradamaQAPreviousSunDay"] : []
        app.launchArguments = ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"] + largeText + previousSunDay
        app.launch()
        defer { app.terminate() }

        let next = app.buttons["onboarding.next"]
        if next.waitForExistence(timeout: 8) {
            next.tap()
            XCTAssertTrue(app.staticTexts.matching(identifier: "onboarding.title")
            .matching(NSPredicate(format: "label == %@", "集めて、ホーム画面にも飾れる"))
            .firstMatch.waitForExistence(timeout: 15))
            next.tap()
            let city = app.buttons["onboarding.city"]
            XCTAssertTrue(city.waitForExistence(timeout: 15))
            city.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 15))
            search.tap()
            search.typeText("上越")
            let result = app.buttons["citySearch.result.6825489"]
            XCTAssertTrue(result.waitForExistence(timeout: 25))
            result.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        }
        XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 60))
        app.terminate()

        for (language, locale) in [("ja", "ja_JP"), ("en", "en_US")] {
            app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", locale] + largeText + previousSunDay
            app.launch()
            XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 60))
            if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_DAILY_LABEL"] == "1" {
                let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "weather.daily.row.")).firstMatch
                XCTAssertTrue(row.waitForExistence(timeout: 15))
                let expected = language == "ja" ? "一日の最大降水確率" : "daily maximum precipitation probability"
                XCTAssertTrue(row.label.localizedCaseInsensitiveContains(expected), row.label)
            }
            sleep(4) // 空玉の描画アニメーションが落ち着いてから撮る。
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "website-weather-\(language)"
            shot.lifetime = .keepAlways
            add(shot)
            if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_ORB_DETAIL"] == "1" {
                let content = app.scrollViews["weather.content"]
                let todayOrb = app.descendants(matching: .any)["weather.todayOrb"]
                for _ in 0..<8 {
                    if todayOrb.exists && todayOrb.isHittable { break }
                    content.swipeUp()
                }
                XCTAssertTrue(todayOrb.exists && todayOrb.isHittable)
                todayOrb.tap()
                let detail = app.scrollViews["orb.detail.scroll"]
                XCTAssertTrue(detail.waitForExistence(timeout: 15))
                let note = language == "ja" ? "予報の記録です。今の天気と異なることがあります。" : "A record based on forecast data. It may differ from the current weather."
                XCTAssertTrue(detail.staticTexts[note].waitForExistence(timeout: 10))
                let detailShot = XCTAttachment(screenshot: app.screenshot())
                detailShot.name = "website-orb-detail-\(language)"
                detailShot.lifetime = .keepAlways
                add(detailShot)
                app.buttons["orb.detail.close"].tap()
                app.buttons["orb.collection.close"].tap()
                XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 10))
            }
            if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_SETTINGS"] == "1" {
                let settings = app.buttons[language == "ja" ? "設定" : "Settings"].firstMatch
                XCTAssertTrue(settings.waitForExistence(timeout: 10))
                settings.tap()
                let settingsBar = app.navigationBars[language == "ja" ? "設定" : "Settings"]
                XCTAssertTrue(settingsBar.waitForExistence(timeout: 10))
                let settingsShot = XCTAttachment(screenshot: app.screenshot())
                settingsShot.name = "website-settings-\(language)"
                settingsShot.lifetime = .keepAlways
                add(settingsShot)
                settingsBar.buttons[language == "ja" ? "閉じる" : "Close"].tap()
                XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 10))
            }
            let collection = app.buttons.matching(NSPredicate(
                format: "label BEGINSWITH %@", language == "ja" ? "空玉コレクションを開く" : "Open the sky collection"
            )).firstMatch
            XCTAssertTrue(collection.waitForExistence(timeout: 10))
            collection.tap()
            let close = app.buttons["orb.collection.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_SAMPLE"] == "1" {
                let previous = app.buttons["chevron.left"].firstMatch
                XCTAssertTrue(previous.waitForExistence(timeout: 10))
                previous.tap()
                XCTAssertTrue(app.staticTexts[language == "ja" ? "この月の空玉" : "Orbs in selected month"].waitForExistence(timeout: 10))
                XCTAssertTrue(app.buttons[language == "ja" ? "この月の空を共有" : "Share selected month's sky"].waitForExistence(timeout: 10))
            }
            sleep(2)
            let collectionShot = XCTAttachment(screenshot: app.screenshot())
            collectionShot.name = "website-collection-\(language)"
            collectionShot.lifetime = .keepAlways
            add(collectionShot)
            if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_SAMPLE"] == "1" {
                let lookBack = app.buttons.matching(NSPredicate(
                    format: "label CONTAINS %@", language == "ja" ? "この月をふりかえる" : "Look back"
                )).firstMatch
                XCTAssertTrue(lookBack.waitForExistence(timeout: 10))
                lookBack.tap()
                let summaryBar = app.navigationBars[language == "ja" ? "月の振り返り" : "Monthly look-back"]
                XCTAssertTrue(summaryBar.waitForExistence(timeout: 10))
                XCTAssertTrue(app.staticTexts[language == "ja" ? "各空玉を保存した時の予報にもとづく記録です" : "Based on forecasts when each orb was saved."].waitForExistence(timeout: 10))
                XCTAssertTrue(summaryBar.buttons[language == "ja" ? "この月の空を共有" : "Share selected month's sky"].waitForExistence(timeout: 10))
                let summaryClose = summaryBar.buttons[language == "ja" ? "閉じる" : "Close"].firstMatch
                XCTAssertTrue(summaryClose.waitForExistence(timeout: 10))
                sleep(2)
                let summaryShot = XCTAttachment(screenshot: app.screenshot())
                summaryShot.name = "website-month-\(language)"
                summaryShot.lifetime = .keepAlways
                add(summaryShot)
                if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_SHARE_PREVIEW"] == "1" {
                    let share = summaryBar.buttons[language == "ja" ? "この月の空を共有" : "Share selected month's sky"].firstMatch
                    share.tap()
                    let activity = app.otherElements["ActivityListView"].firstMatch
                    XCTAssertTrue(activity.waitForExistence(timeout: 10))
                    let preview = XCTAttachment(screenshot: app.screenshot())
                    preview.name = "website-month-share-preview-\(language)"
                    preview.lifetime = .keepAlways
                    add(preview)
                    if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_SAVE_SAMPLE"] == "1" {
                        XCTAssertEqual(ProcessInfo.processInfo.environment["SIMULATOR_UDID"], "F4803019-14BA-4B89-898B-C3990E0D5E7E")
                        let save = activity.cells.matching(NSPredicate(format: "label IN %@", ["画像を保存", "Save Image"])).firstMatch
                        XCTAssertTrue(save.waitForExistence(timeout: 10))
                        save.tap() // このテストは見本専用 Simulator でのみ実行する。
                    } else {
                        // 共有シート右上を閉じる。下スワイプは背後のシートまで閉じることがある。
                        let closeY = largeText.isEmpty ? 0.50 : 0.115
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: closeY)).tap()
                        XCTAssertTrue(activity.waitForNonExistence(timeout: 10))
                    }
                    if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_SAVE_SAMPLE"] == "1" {
                        sleep(2) // システムの保存処理とシート遷移が終わるのを待つ。
                    } else {
                        XCTAssertTrue(summaryBar.waitForExistence(timeout: 10))
                    }
                }
                if !largeText.isEmpty && summaryBar.exists {
                    let summaryScroll = app.scrollViews["month.summary.content"]
                    XCTAssertTrue(summaryScroll.waitForExistence(timeout: 10))
                    let statLabel = app.staticTexts[language == "ja" ? "集めた空" : "Skies collected"]
                    for _ in 0..<8 {
                        if statLabel.exists && statLabel.isHittable { break }
                        summaryScroll.swipeUp()
                    }
                    XCTAssertTrue(statLabel.exists && statLabel.isHittable)
                    let statsShot = XCTAttachment(screenshot: app.screenshot())
                    statsShot.name = "website-month-stats-\(language)"
                    statsShot.lifetime = .keepAlways
                    add(statsShot)
                }
                if summaryBar.exists {
                    summaryClose.tap()
                } else {
                    XCTAssertTrue(close.waitForExistence(timeout: 10))
                }
            }
            if language == "ja" && ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_CATALOG"] == "1" {
                let heading = app.staticTexts["空玉ずかん"]
                for _ in 0..<10 {
                    if heading.exists && heading.isHittable { break }
                    app.swipeUp()
                }
                XCTAssertTrue(heading.exists && heading.isHittable)
                let catalogShot = XCTAttachment(screenshot: app.screenshot())
                catalogShot.name = "website-catalog-ja"
                catalogShot.lifetime = .keepAlways
                add(catalogShot)
            }
            if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_MAGIC_HINT"] == "1" {
                let hint = app.staticTexts["orb.catalog.magicHourHint"]
                for _ in 0..<35 {
                    if hint.exists && hint.isHittable { break }
                    app.swipeUp()
                }
                XCTAssertTrue(hint.exists && hint.isHittable, "\(language) magic hour hint")
                XCTAssertTrue(hint.label.contains(language == "ja" ? "今日の予報" : "today's forecast"), hint.label)
                let hintShot = XCTAttachment(screenshot: app.screenshot())
                hintShot.name = "orb-magic-hint-\(language)"
                hintShot.lifetime = .keepAlways
                add(hintShot)
            }
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 10))
            if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_MAGIC_HINT"] == "1",
               ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_DETAILS_AFTER_MAGIC"] != "1" {
                app.terminate()
                continue
            }
            let content = app.scrollViews["weather.content"]
            XCTAssertTrue(content.waitForExistence(timeout: 10))
            let details = app.scrollViews["weather.details"]
            let heading = app.staticTexts[language == "ja" ? "傘指数" : "Umbrella index"].firstMatch
            // Large accessibility text expands every preceding forecast card.
            for _ in 0..<45 {
                let visible = app.frame.insetBy(dx: 0, dy: 100)
                if details.exists && heading.exists && visible.contains(heading.frame) { break }
                let scrollDown = !heading.exists || heading.frame.minY > visible.maxY - 30
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: scrollDown ? 0.70 : 0.40))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: scrollDown ? 0.50 : 0.60))
                start.press(forDuration: 0.05, thenDragTo: end)
            }
            if !(details.exists && heading.exists && app.frame.insetBy(dx: 0, dy: 100).contains(heading.frame)) {
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = "details-unreachable-\(language)"
                hierarchy.lifetime = .keepAlways
                add(hierarchy)
                let screenshot = XCTAttachment(screenshot: app.screenshot())
                screenshot.name = "details-unreachable-screen-\(language)"
                screenshot.lifetime = .keepAlways
                add(screenshot)
            }
            XCTAssertTrue(details.exists && details.isHittable)
            XCTAssertTrue(heading.exists && app.frame.insetBy(dx: 0, dy: 100).contains(heading.frame), "\(language) details heading is not fully visible")
            let detailsShot = XCTAttachment(screenshot: app.screenshot())
            detailsShot.name = "website-weather-details-\(language)"
            detailsShot.lifetime = .keepAlways
            add(detailsShot)
            if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_DETAILS_CARD_QA"] == "1" {
                let visible = app.frame.insetBy(dx: 10, dy: 100)
                let umbrella = app.descendants(matching: .any).matching(identifier: "weather.details.umbrellaValue").firstMatch
                for _ in 0..<12 {
                    if umbrella.exists && visible.contains(umbrella.frame) { break }
                    let scrollDown = !umbrella.exists || umbrella.frame.maxY > visible.maxY
                    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: scrollDown ? 0.70 : 0.40))
                    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
                    start.press(forDuration: 0.05, thenDragTo: end)
                }
                XCTAssertTrue(umbrella.exists && visible.contains(umbrella.frame), "\(language) umbrella value is not fully visible")
                let expected = language == "ja" ? "今後10時間の最大降水確率" : "Highest hourly chance in the next 10 hours"
                let unavailable = language == "ja" ? "情報なし" : "unavailable"
                XCTAssertTrue(umbrella.label.localizedCaseInsensitiveContains(expected) || umbrella.label.localizedCaseInsensitiveContains(unavailable), umbrella.label)
                let umbrellaShot = XCTAttachment(screenshot: app.screenshot())
                umbrellaShot.name = "details-umbrella-complete-\(language)"
                umbrellaShot.lifetime = .keepAlways
                add(umbrellaShot)

                let laundry = app.descendants(matching: .any).matching(identifier: "weather.details.laundryValue").firstMatch
                for _ in 0..<5 {
                    let exposed = details.frame.intersection(visible)
                    if laundry.exists && exposed.contains(CGPoint(x: laundry.frame.midX, y: laundry.frame.midY)) { break }
                    XCTAssertFalse(exposed.isNull || exposed.isEmpty)
                    let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: exposed.maxX - 30, dy: exposed.midY))
                    let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: exposed.minX + 30, dy: exposed.midY))
                    start.press(forDuration: 0.05, thenDragTo: end)
                }
                XCTAssertTrue(laundry.exists && details.frame.intersection(visible).contains(CGPoint(x: laundry.frame.midX, y: laundry.frame.midY)), "\(language) laundry card is not reachable")
                XCTAssertTrue(laundry.label.localizedCaseInsensitiveContains(language == "ja" ? "洗濯指数" : "Laundry index"), laundry.label)
                let laundryShot = XCTAttachment(screenshot: app.screenshot())
                laundryShot.name = "details-laundry-\(language)"
                laundryShot.lifetime = .keepAlways
                add(laundryShot)
            }
            if ProcessInfo.processInfo.environment["SORADAMA_WEBSITE_SUN"] == "1" {
                let prefix = language == "ja" ? "日の出 " : "Sunrise "
                let sun = app.otherElements.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
                for _ in 0..<12 {
                    let visible = details.frame.intersection(app.frame.insetBy(dx: 10, dy: 80))
                    if sun.exists && sun.frame.minX >= visible.minX && sun.frame.maxX <= visible.maxX { break }
                    XCTAssertFalse(visible.isNull || visible.isEmpty)
                    let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.maxX - 30, dy: visible.midY))
                    let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.minX + 30, dy: visible.midY))
                    start.press(forDuration: 0.05, thenDragTo: end)
                }
                XCTAssertTrue(sun.exists && app.frame.intersects(sun.frame))
                if !previousSunDay.isEmpty { XCTAssertTrue(sun.label.contains("2026"), sun.label) }
                let sunShot = XCTAttachment(screenshot: app.screenshot())
                sunShot.name = "website-sun-\(language)"
                sunShot.lifetime = .keepAlways
                add(sunShot)
                for _ in 0..<8 {
                    if sun.frame.maxY <= app.frame.maxY - 80 { break }
                    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
                    start.press(forDuration: 0.05, thenDragTo: end)
                }
                XCTAssertLessThanOrEqual(sun.frame.maxY, app.frame.maxY - 80)
                let bottomShot = XCTAttachment(screenshot: app.screenshot())
                bottomShot.name = "website-sun-bottom-\(language)"
                bottomShot.lifetime = .keepAlways
                add(bottomShot)
            }
            app.terminate()
        }
    }
}
