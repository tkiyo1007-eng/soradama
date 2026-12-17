import XCTest

private func partlyCloudyQAHeader(language: String) -> String {
    language == "ja" ? "上越市、晴れ時々くもり、現在16°、最高20°、最低11°"
        : "Joetsu, Partly cloudy, now 16°, high 20°, low 11°"
}

@MainActor final class QuickRainSummaryUITests: XCTestCase {
    func testOutingJapanese() { checkOuting(language: "ja", maximum: false) }
    func testOutingEnglish() { checkOuting(language: "en", maximum: false) }
    func testOutingEnglishMaximum() { checkOuting(language: "en", maximum: true) }

    private func checkOuting(language: String, maximum: Bool) {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAOuting",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        defer { app.terminate() }
        let evening = app.buttons["weather.outing.18"]
        guard evening.waitForExistence(timeout: 20) else { return XCTFail("Missing evening forecast") }
        XCTAssertTrue(app.buttons["weather.outing.8"].label.contains("9°"))
        XCTAssertTrue(app.buttons["weather.outing.12"].label.contains("20°"))
        XCTAssertTrue(evening.label.contains("80%") && evening.label.contains("10°"), evening.label)
        let page = app.scrollViews["weather.content"]
        let viewport = app.frame.intersection(page.frame).insetBy(dx: 0, dy: 12)
        if maximum {
            let middle = page.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
            for _ in 0..<14 {
                if viewport.contains(evening.frame) && evening.isHittable { break }
                let limit = viewport.height * 0.35
                let delta = max(-limit, min(limit, viewport.midY - evening.frame.midY))
                middle.press(forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: delta)),
                             withVelocity: .slow, thenHoldForDuration: 0.2)
            }
        }
        func capture(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "\(language)\(maximum ? "-max" : "")-\(name)"
            shot.lifetime = .keepAlways
            add(shot)
        }
        capture("outing")
        XCTAssertTrue(evening.isHittable)
        evening.tap()
        let column = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND selected == true", "weather.hourly.hour."
        )).firstMatch
        let visible = NSPredicate { _, _ in
            column.exists && column.isHittable && app.frame.contains(column.frame)
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: visible, object: nil)], timeout: 15)
        capture("hour")
        XCTAssertEqual(result, .completed)
        XCTAssertTrue(column.exists && column.label.contains("80") && column.label.contains("10"), "Expected the 18:00 rain column")
    }

    func testQuickRadar() {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQARainChanges",
                               "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        defer { app.terminate() }
        let button = app.buttons["weather.quickRadar"]
        XCTAssertTrue(button.waitForExistence(timeout: 20) && button.isHittable)
        button.tap()
        XCTAssertTrue(app.maps.firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 50))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "quick-radar"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testNoQuickRadarOutsideCoverage() {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQARadarOutsideCoverage", "-SoradamaQARainChanges"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["weather.quickRainSummary"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["weather.quickRadar"].exists)
    }

    func testRainStartsJapanese() { checkRainJump(language: "ja", maximum: false, change: .starts) }
    func testRainStopsAndReturnsJapanese() { checkRainJump(language: "ja", maximum: false, change: .stops) }
    func testRainStartsEnglishMaximum() { checkRainJump(language: "en", maximum: true, change: .starts) }

    func testJumpToRainPeakJapanese() { checkRainJump(language: "ja", maximum: false) }
    func testJumpToRainPeakJapaneseMaximum() { checkRainJump(language: "ja", maximum: true) }
    func testJumpToRainPeakEnglishMaximum() { checkRainJump(language: "en", maximum: true) }

    func testVoiceOverOpensRainPeakJapanese() async throws { try await checkVoiceOverPeak(language: "ja") }
    func testVoiceOverOpensRainPeakEnglish() async throws { try await checkVoiceOverPeak(language: "en") }

    private func checkVoiceOverPeak(language: String) async throws {
        #if targetEnvironment(simulator) && compiler(>=6.4)
        guard #available(iOS 27.0, *) else { throw XCTSkip("Requires the iOS 27 VoiceOver test service") }
        continueAfterFailure = false
        let voiceOver = XCUIDevice.shared.voiceOverService
        let wasEnabled = voiceOver.isEnabled
        addTeardownBlock { @MainActor in
            if !wasEnabled && voiceOver.isEnabled { try voiceOver.disable() }
            XCTAssertEqual(voiceOver.isEnabled, wasEnabled)
        }
        let app = XCUIApplication()
        let japanese = language == "ja"
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQALateRainPeak",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", japanese ? "ja_JP" : "en_US"]
        app.launch()
        defer { app.terminate() }
        let summary = app.buttons["weather.quickRainSummary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 15) && summary.isHittable)
        if !wasEnabled { try voiceOver.enable() }
        XCTAssertTrue(voiceOver.isEnabled)

        var speech = try voiceOver.currentSpeech().utterance
        var visited = [speech]
        let timeframe = japanese ? "今後10時間" : "next 10 hours"
        let percent = japanese ? "70パーセント" : "70 percent"
        func matchesSummary(_ utterance: String) -> Bool {
            utterance.contains(timeframe) && utterance.contains(percent)
        }
        for _ in 0..<20 {
            if matchesSummary(speech) { break }
            speech = try voiceOver.moveForward().utterance
            visited.append(speech)
        }
        XCTAssertTrue(matchesSummary(speech), visited.joined(separator: "\n"))
        summary.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()

        let column = app.descendants(matching: .any)["weather.hourly.hour.8"].firstMatch
        XCTAssertTrue(column.wait(for: \.isSelected, toEqual: true, timeout: 5), column.debugDescription)
        let fields = column.label.components(separatedBy: japanese ? "、" : ", ")
        XCTAssertGreaterThanOrEqual(fields.count, 3, column.label)
        let dateAndTime = Array(fields.prefix(2))
        let chance = japanese ? "表示時刻から1時間の降水確率70パーセント" : "70 percent chance of precipitation for the following hour"
        func matchesColumn(_ utterance: String) -> Bool {
            dateAndTime.allSatisfy { utterance.localizedStandardContains($0) }
                && utterance.contains(chance) && !utterance.contains(timeframe)
        }
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            speech = try voiceOver.currentSpeech().utterance
            if matchesColumn(speech) { break }
            try await Task.sleep(for: .milliseconds(200))
        } while .now < deadline
        XCTAssertTrue(matchesColumn(speech), "Expected \(column.label). VoiceOver reported: \(speech)")
        #else
        throw XCTSkip("Requires a simulator and a toolchain with the iOS 27 VoiceOver test service")
        #endif
    }

    func testRainPeakSelectionAfterForecastReplacement() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAReplaceRainPeak",
                               "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        defer { app.terminate() }

        let summary = app.buttons["weather.quickRainSummary"]
        let original = app.descendants(matching: .any)["weather.hourly.hour.8"].firstMatch
        let revised = app.descendants(matching: .any)["weather.hourly.hour.6"].firstMatch
        let replace = app.buttons["qa.replaceRainPeak"]
        XCTAssertTrue(summary.waitForExistence(timeout: 15))
        summary.tap()
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        XCTAssertTrue(original.isSelected)
        XCTAssertTrue(original.label.contains("70パーセント"), original.label)
        let originalX = original.frame.midX

        // Reinstating the original forecast must not revive the old selection either.
        for (oldChance, newChance) in [(10, 85), (70, 10), (10, 85)] {
            replace.tap()
            let reloaded = NSPredicate { _, _ in
                original.exists && revised.exists && original.label.contains("\(oldChance)パーセント")
                    && revised.label.contains("\(newChance)パーセント")
            }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: reloaded, object: nil)], timeout: 5),
                           .completed, "Expected updated chances \(oldChance)% and \(newChance)%")
            XCTAssertFalse(original.isSelected, "The previous peak remains selected in the new forecast")
            XCTAssertFalse(revised.isSelected, "Updating the forecast must not select a column for the user")
            XCTAssertEqual(original.frame.midX, originalX, accuracy: 4, "Updating the forecast must not scroll the hourly rows")
        }
        let page = app.scrollViews["weather.content"]
        XCTAssertTrue(app.revealWeatherDetail(summary, scrolling: page))
        XCTAssertTrue(summary.label.contains("85パーセント"), summary.label)
        summary.tap()
        XCTAssertTrue(revised.isSelected && revised.isHittable, revised.debugDescription)
        XCTAssertFalse(original.isSelected)
    }

    private enum RainChange { case starts, stops }

    private func checkRainJump(language: String, maximum: Bool, change: RainChange? = nil) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", change == nil ? "-SoradamaQALateRainPeak" : "-SoradamaQARainChanges",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if change == .stops { app.launchArguments += ["-SoradamaQAWinterWeather", "rain"] }
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        defer { app.terminate() }
        let summary = app.buttons["weather.quickRainSummary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 15))
        let header = app.otherElements["weather.header"]
        if change != .stops { XCTAssertEqual(header.label, partlyCloudyQAHeader(language: language)) }
        let page = app.scrollViews["weather.content"]
        if maximum {
            let headerShot = XCTAttachment(screenshot: app.screenshot())
            headerShot.name = "umbrella-header-\(language)-max"
            headerShot.lifetime = .keepAlways
            add(headerShot)
            let viewport = page.frame.intersection(app.frame).insetBy(dx: 0, dy: 8)
            let middle = page.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
            for _ in 0..<12 {
                if viewport.contains(summary.frame) && summary.isHittable { break }
                let limit = viewport.height * 0.35
                let delta = max(-limit, min(limit, viewport.midY - summary.frame.midY))
                middle.press(forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: delta)),
                             withVelocity: .slow, thenHoldForDuration: 0.2)
            }
            XCTAssertTrue(viewport.contains(summary.frame) && summary.isHittable,
                          "Summary \(summary.frame) should fit in \(viewport)")
        } else {
            XCTAssertTrue(summary.isHittable, "The umbrella summary should be visible when the app opens")
        }
        XCTAssertTrue(summary.label.contains(change == nil ? "70" : "80"), summary.label)
        if let change {
            XCTAssertTrue(summary.label.contains(language == "ja" ? "強い雨" : "Heavy rain"), summary.label)
            XCTAssertTrue(summary.label.contains("21 mm"), summary.label)
            let onset = language == "ja" ? "ごろから雨" : "Rain starting around"
            XCTAssertTrue(summary.label.contains(change == .stops ? "ごろから再び雨" : onset), summary.label)
            XCTAssertTrue(summary.label.contains(language == "ja" ? "ごろにやむ見込み" : "Rain should stop around"), summary.label)
        }
        let home = XCTAttachment(screenshot: app.screenshot())
        home.name = "umbrella-home-\(language)"
        home.lifetime = .keepAlways
        add(home)
        summary.tap()
        // The transition is distinct from the probability peak.
        let target = change == .starts ? 2 : (change == .stops ? 3 : 8)
        let column = app.descendants(matching: .any)["weather.hourly.hour.\(target)"].firstMatch
        let scroller = app.scrollViews["weather.hourly.scroll"]
        // All fixed top-bar buttons share this button's vertical bounds.
        let settings = app.buttons[language == "ja" ? "設定" : "Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let visibleSelection = NSPredicate { _, _ in
            guard column.exists, column.isSelected, column.isHittable, scroller.exists else { return false }
            let screen = app.frame
            let toolbarBottom = settings.frame.maxY
            let belowToolbar = CGRect(x: screen.minX, y: toolbarBottom, width: screen.width,
                                      height: max(0, screen.maxY - toolbarBottom))
            let visible = scroller.frame.intersection(page.frame).intersection(belowToolbar)
            let selected = column.frame
            return !selected.isEmpty && visible.contains(selected)
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: visibleSelection, object: nil)], timeout: 10)
        let detail = XCTAttachment(screenshot: app.screenshot())
        detail.name = "umbrella-hourly-\(language)"
        detail.lifetime = .keepAlways
        add(detail)
        XCTAssertEqual(result, .completed,
                       "Selected \(column.frame), hourly scroll \(scroller.frame), page \(page.frame), toolbar bottom \(settings.frame.maxY)")
        let chance = change == .starts ? "60" : (change == .stops ? "10" : "70")
        XCTAssertTrue(column.label.contains(chance), column.label)
        if let change {
            if change == .starts { XCTAssertTrue(column.label.contains("1.5"), column.label) }
            let marker = change == .stops ? "やみそう" : (language == "ja" ? "降り始め" : "Rain starts")
            XCTAssertTrue(column.label.contains(marker), column.label)
            if change == .stops {
                let later = app.descendants(matching: .any)["weather.hourly.hour.6"].firstMatch
                // 端に数文字だけ見える状態でも isHittable は true になる。
                let visible = scroller.frame.intersection(app.frame)
                if !later.exists || !visible.contains(later.frame) {
                    let origin = scroller.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
                    origin.press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: -visible.width * 0.28, dy: 0)),
                                 withVelocity: .slow, thenHoldForDuration: 0.3)
                }
                XCTAssertTrue(visible.contains(later.frame), later.debugDescription)
                XCTAssertTrue(later.label.contains("再び雨"), later.label)
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "rain-again"
                shot.lifetime = .keepAlways
                add(shot)
            }
        }
    }

    func testVisibilityDetailsCapture() throws { try checkVisibilityDetails(language: "ja", maximum: false) }
    func testVisibilityDetailsJapaneseMaximum() throws { try checkVisibilityDetails(language: "ja", maximum: true) }
    func testVisibilityDetailsEnglishMaximum() throws { try checkVisibilityDetails(language: "en", maximum: true) }

    private func checkVisibilityDetails(language: String, maximum: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let english = language == "en"
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAVisibility", "-AppleLanguages", "(\(language))", "-AppleLocale", english ? "en_US" : "ja_JP"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        let page = app.scrollViews["weather.content"]
        let details = app.scrollViews["weather.details"]
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        let humidity = app.otherElements.matching(NSPredicate(format: "label CONTAINS %@", english ? "Visibility" : "視程")).firstMatch
        if maximum {
            XCTAssertFalse(details.exists)
            XCTAssertTrue(app.revealWeatherDetail(humidity, scrolling: page), humidity.debugDescription)
        } else {
            XCTAssertTrue(app.revealWeatherDetail(details, scrolling: page), details.debugDescription)
            for _ in 0..<10 {
                if humidity.exists && details.frame.contains(humidity.frame) { break }
                details.swipeLeft()
            }
            XCTAssertTrue(humidity.exists && details.frame.contains(humidity.frame))
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "humidity-visibility-\(language)-\(maximum ? "max" : "standard")"
        shot.lifetime = .keepAlways
        add(shot)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }
    func testBackupInvalidOrbJapanese() throws { try checkBackupInvalidOrb(language: "ja") }
    func testBackupInvalidOrbEnglish() throws { try checkBackupInvalidOrb(language: "en") }

    private func checkBackupInvalidOrb(language: String) throws {
        continueAfterFailure = false
        let english = language == "en"
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAInvalidOrbHumidity", "-AppleLanguages", "(\(language))", "-AppleLocale", english ? "en_US" : "ja_JP", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch(); defer { app.terminate() }
        let todayOrb = app.descendants(matching: .any)["weather.todayOrb"].firstMatch
        XCTAssertTrue(todayOrb.waitForExistence(timeout: 15))
        app.buttons[english ? "Settings" : "設定"].tap()
        let backup = app.buttons[english ? "Back Up Orbs" : "空玉をバックアップ"]
        let list = app.collectionViews.firstMatch
        for _ in 0..<10 where !backup.isHittable { list.swipeUp() }
        XCTAssertTrue(backup.isHittable)
        backup.tap()
        let alert = app.alerts[english ? "Orb Backup" : "空玉バックアップ"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        let text = english ? "Some orbs aren't supported by the backup format, so the backup couldn't be created. Your records haven't changed." : "空玉の一部がバックアップ形式に対応していないため、作成できませんでした。記録は変更されていません。"
        XCTAssertTrue(alert.staticTexts[text].exists)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
        alert.buttons["OK"].tap()
        app.buttons[english ? "Close" : "閉じる"].firstMatch.tap()
        XCTAssertTrue(todayOrb.waitForExistence(timeout: 10))
    }
    func testCancelRestoreJapaneseMaximum() throws { try checkCancelRestore(language: "ja") }
    func testCancelRestoreEnglishMaximum() throws { try checkCancelRestore(language: "en") }

    private func checkCancelRestore(language: String) throws {
        continueAfterFailure = false
        let english = language == "en"
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))", "-AppleLocale", english ? "en_US" : "ja_JP", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch(); defer { app.terminate() }
        let todayOrb = app.descendants(matching: .any)["weather.todayOrb"].firstMatch
        XCTAssertTrue(todayOrb.waitForExistence(timeout: 15))
        app.buttons[english ? "Settings" : "設定"].tap()
        let restore = app.buttons[english ? "Restore from Backup" : "バックアップから復元"]
        let list = app.collectionViews.firstMatch
        for _ in 0..<10 where !restore.isHittable { list.swipeUp() }
        XCTAssertTrue(restore.isHittable)
        restore.tap()
        let cancel = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["キャンセル", "Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        cancel.tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts[english ? "Orb Backup" : "空玉バックアップ"].exists)
        app.buttons[english ? "Close" : "閉じる"].firstMatch.tap()
        XCTAssertTrue(todayOrb.waitForExistence(timeout: 10))
    }
    func testInvalidPressureJapanese() throws { try checkInvalidPressure(language: "ja") }
    func testInvalidPressureEnglish() throws { try checkInvalidPressure(language: "en") }
    func testInvalidPressureJapaneseMaximum() throws { try checkInvalidPressure(language: "ja", maximum: true) }
    func testInvalidPressureEnglishMaximum() throws { try checkInvalidPressure(language: "en", maximum: true) }

    private func checkInvalidPressure(language: String, maximum: Bool = false) throws {
        continueAfterFailure = false
        let english = language == "en"
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAInvalidPressure", "-AppleLanguages", "(\(language))", "-AppleLocale", english ? "en_US" : "ja_JP"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        let page = app.scrollViews["weather.content"]
        let details = app.scrollViews["weather.details"]
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        let card = app.staticTexts.matching(identifier: "weather.details.pressure").matching(NSPredicate(format: "label == %@", english ? "Pressure" : "気圧")).firstMatch
        let missing = app.staticTexts.matching(identifier: "weather.details.pressure").matching(NSPredicate(format: "label == %@", english ? "No data" : "データなし")).firstMatch
        if maximum {
            XCTAssertFalse(details.exists)
            XCTAssertTrue(app.revealWeatherDetail(card, scrolling: page), card.debugDescription)
            XCTAssertTrue(app.revealWeatherDetail(missing, scrolling: page, alsoShowing: card), missing.debugDescription)
        } else {
            XCTAssertTrue(app.revealWeatherDetail(details, scrolling: page), details.debugDescription)
            for _ in 0..<10 {
                if card.exists && missing.exists && details.frame.contains(card.frame) && details.frame.contains(missing.frame) { break }
                details.swipeLeft()
            }
            XCTAssertTrue(card.exists && details.frame.contains(card.frame), "気圧カード全体が見えていない: \(card.frame)")
            XCTAssertTrue(missing.exists && details.frame.contains(missing.frame))
        }
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }
    func testSettingsJapaneseMaximumAccessibility() throws { try checkSettingsAccessibility(language: "ja") }
    func testSettingsEnglishMaximumAccessibility() throws { try checkSettingsAccessibility(language: "en") }

    private func checkSettingsAccessibility(language: String) throws {
        continueAfterFailure = false
        let english = language == "en"
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))", "-AppleLocale", english ? "en_US" : "ja_JP", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch(); defer { app.terminate() }
        let settings = app.buttons[english ? "Settings" : "設定"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let close = app.buttons[english ? "Close" : "閉じる"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        let units = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", english ? "Units" : "単位")).firstMatch
        XCTAssertTrue(units.exists)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
        let list = app.collectionViews.firstMatch
        let notificationDescription = app.staticTexts["settings.notification.description"]
        for _ in 0..<12 {
            if notificationDescription.exists && notificationDescription.isHittable { break }
            list.swipeUp()
        }
        XCTAssertTrue(notificationDescription.exists && notificationDescription.isHittable)
        let notificationText = notificationDescription.label
        XCTAssertTrue(notificationText.contains(english ? "12 hours" : "12時間"), notificationText)
        XCTAssertTrue(notificationText.contains(english ? "30 minutes" : "30分"), notificationText)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
        let attribution = app.buttons["settings.attribution"]
        for _ in 0..<16 {
            if attribution.exists && attribution.isHittable { break }
            list.swipeUp()
        }
        XCTAssertTrue(attribution.exists && attribution.isHittable)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
        close.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
    }
    func testCompactWeatherJapaneseMaximum() throws { try checkCompactWeather(language: "ja") }
    func testCompactWeatherEnglishMaximum() throws { try checkCompactWeather(language: "en") }

    private func checkCompactWeather(language: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQACompactWidth", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch(); defer { app.terminate() }
        let scroll = app.scrollViews["weather.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        XCTAssertLessThanOrEqual(scroll.frame.width, 321)
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.exists)
        let rain = app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch
        XCTAssertTrue(rain.exists)
        let daily = app.otherElements["weather.daily.row.0"]
        for _ in 0..<20 where !daily.isHittable { scroll.swipeUp() }
        XCTAssertTrue(daily.isHittable)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }

    func testExistingOrbWaitingJapaneseMaximum() throws { try checkExistingOrbWaiting(language: "ja") }
    func testExistingOrbWaitingEnglishMaximum() throws { try checkExistingOrbWaiting(language: "en") }

    private func checkExistingOrbWaiting(language: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAEmptyDaily", "-SoradamaQAExistingOrb", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        if ProcessInfo.processInfo.environment["SORADAMA_COMPACT_QA"] == "1" { app.launchArguments.append("-SoradamaQACompactWidth") }
        app.launch(); defer { app.terminate() }
        let scroll = app.scrollViews["weather.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        let waiting = app.otherElements["orbWaitingCard"]
        if ProcessInfo.processInfo.environment["SORADAMA_COMPACT_QA"] == "1" { XCTAssertLessThanOrEqual(scroll.frame.width, 321) }
        for _ in 0..<8 where !waiting.isHittable { scroll.swipeUp() }
        XCTAssertTrue(waiting.isHittable)
        let retained = language == "ja" ? "保存済みの今日の空玉をそのまま残しています" : "Your existing orb for today is kept unchanged"
        XCTAssertTrue(waiting.label.contains(retained), waiting.label)
        let orb = app.buttons["weather.todayOrb"]
        for _ in 0..<10 where !orb.isHittable { scroll.swipeUp() }
        XCTAssertTrue(orb.isHittable)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }

    func testEmptyDailyJapaneseMaximum() throws { try checkEmptyDaily(language: "ja") }
    func testEmptyDailyEnglishMaximum() throws { try checkEmptyDaily(language: "en") }

    private func checkEmptyDaily(language: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAEmptyDaily", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        if ProcessInfo.processInfo.environment["SORADAMA_COMPACT_QA"] == "1" { app.launchArguments.append("-SoradamaQACompactWidth") }
        app.launch(); defer { app.terminate() }
        let scroll = app.scrollViews["weather.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        let header = app.otherElements["weather.header"]
        if ProcessInfo.processInfo.environment["SORADAMA_COMPACT_QA"] == "1" { XCTAssertLessThanOrEqual(scroll.frame.width, 321) }
        XCTAssertTrue(header.exists)
        XCTAssertTrue(header.label.contains(language == "ja" ? "今日の最高・最低気温は情報なし" : "Today's high and low temperatures are unavailable"), header.label)
        let waiting = app.otherElements["orbWaitingCard"]
        for _ in 0..<8 where !waiting.isHittable { scroll.swipeUp() }
        XCTAssertTrue(waiting.isHittable)
        XCTAssertTrue(waiting.label.contains(language == "ja" ? "今日の空玉はまだ記録されず" : "Today’s orb has not been recorded"), waiting.label)
        XCTAssertFalse(app.buttons["weather.todayOrb"].exists)
        let message = app.staticTexts[language == "ja" ? "表示できる日別予報がありません" : "No daily forecast available"]
        for _ in 0..<20 where !message.isHittable { scroll.swipeUp() }
        XCTAssertTrue(message.isHittable)
        XCTAssertFalse(app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "weather.daily.row.")).firstMatch.exists)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }

    func testChartWindowJapaneseMaximum() throws { try checkChartWindow(language: "ja") }
    func testChartWindowEnglishMaximum() throws { try checkChartWindow(language: "en") }

    private func checkChartWindow(language: String) throws {
        let app = XCUIApplication()
        let locale = language == "ja" ? "ja_JP" : "en_US"
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))", "-AppleLocale", locale, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        let before = Date()
        app.launch(); defer { app.terminate() }
        let scroll = app.scrollViews["weather.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        let end = app.staticTexts["weather.chart.end"]
        for _ in 0..<20 where !end.isHittable { scroll.swipeUp() }
        XCTAssertTrue(end.isHittable)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("yMMMdjmm")
        let possibleEnds = [before, Date()].compactMap { calendar.dateInterval(of: .hour, for: $0)?.start.addingTimeInterval(23 * 3600) }.map { formatter.string(from: $0) }
        XCTAssertTrue(possibleEnds.contains(where: { end.label.contains($0) }), end.label)
        XCTAssertTrue(app.otherElements["weather.hourly.hour.23"].exists)
        if calendar.isDate(before, equalTo: Date(), toGranularity: .hour) {
            XCTAssertFalse(app.otherElements["weather.hourly.hour.24"].exists)
        }
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }

    func testPartialDailyJapaneseMaximum() throws { try checkPartialDaily(language: "ja") }
    func testPartialDailyEnglishMaximum() throws { try checkPartialDaily(language: "en") }

    func testDailyPrecipitationJapanese() throws { try checkDailyPrecipitation(language: "ja", maximum: false) }
    func testDailyPrecipitationEnglishMaximum() throws { try checkDailyPrecipitation(language: "en", maximum: true) }

    private func checkDailyPrecipitation(language: String, maximum: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let japanese = language == "ja"
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQADailyPrecipitation",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", japanese ? "ja_JP" : "en_US"]
        if maximum {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        defer { app.terminate() }
        let page = app.scrollViews["weather.content"]
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        let help = app.buttons["weather.daily.precipitationHelp"]
        let explanation = app.staticTexts["weather.daily.precipitationExplanation"]
        for _ in 0..<24 where !help.isHittable { page.swipeUp() }
        XCTAssertTrue(help.isHittable)
        XCTAssertEqual(help.label, japanese ? "降水確率の見方" : "How to read the percentages")
        XCTAssertFalse(explanation.exists)
        help.tap()
        XCTAssertTrue(explanation.waitForExistence(timeout: 4))
        XCTAssertFalse(explanation.label.isEmpty)
        help.tap()
        XCTAssertTrue(explanation.waitForNonExistence(timeout: 4))

        // Keep the first complete day visible, including at the largest text size on iPhone SE.
        let firstDay = app.otherElements["weather.daily.row.0"]
        let viewport = page.frame.intersection(app.frame).insetBy(dx: 0, dy: 36)
        let preferredTop = viewport.minY + (maximum ? 18 : 105)
        for _ in 0..<8 {
            let distanceToTarget = firstDay.frame.minY - preferredTop
            if viewport.contains(firstDay.frame), abs(distanceToTarget) < 18 { break }
            let limit = viewport.height * 0.35
            let distance = max(-limit, min(limit, distanceToTarget))
            let start = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                        withVelocity: .slow, thenHoldForDuration: 0.35)
        }
        XCTAssertTrue(viewport.contains(firstDay.frame), "day=\(firstDay.frame) viewport=\(viewport)")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "daily-precipitation-\(language)-\(maximum ? "maximum" : "standard")"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let expected = japanese
            ? ["一日の最大降水確率90パーセント", "一日の最大降水確率0パーセント", "一日の最大降水確率は情報なし", "一日の最大降水確率100パーセント"]
            : ["daily maximum precipitation probability 90 percent", "daily maximum precipitation probability 0 percent", "daily maximum precipitation probability unavailable", "daily maximum precipitation probability 100 percent"]
        for (index, probability) in expected.enumerated() {
            let row = app.otherElements["weather.daily.row.\(index)"]
            XCTAssertTrue(row.exists)
            let label = row.label
            XCTAssertTrue(label.localizedCaseInsensitiveContains(japanese ? "晴れ" : "clear"), label)
            XCTAssertTrue(label.contains(probability), label)
        }
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }

    private func checkPartialDaily(language: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAPartialDaily", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        if ProcessInfo.processInfo.environment["SORADAMA_COMPACT_QA"] == "1" { app.launchArguments.append("-SoradamaQACompactWidth") }
        app.launch(); defer { app.terminate() }
        let scroll = app.scrollViews["weather.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["SORADAMA_COMPACT_QA"] == "1" { XCTAssertLessThanOrEqual(scroll.frame.width, 321) }
        let notice = app.staticTexts["weather.daily.partialNotice"]
        for _ in 0..<20 where !notice.isHittable { scroll.swipeUp() }
        XCTAssertTrue(notice.isHittable)
        XCTAssertEqual(notice.label, language == "ja" ? "一部の日の予報を表示できません" : "Some days of the forecast are unavailable.")
        XCTAssertFalse(app.otherElements["weather.daily.row.3"].exists)
        XCTAssertFalse(app.otherElements["weather.daily.row.10"].exists)
        for id in [0, 1, 2, 4, 5, 6, 7, 8, 9] {
            let row = app.otherElements["weather.daily.row.\(id)"]
            XCTAssertTrue(row.exists, "Missing forecast row \(id)")
            let label = row.label
            let terms = language == "ja"
                ? ["晴れ時々くもり", "最低", "最高", "11°", "20°", "一日の最大降水確率", "20パーセント"]
                : ["partly cloudy", "low", "high", "11°", "20°", "daily maximum precipitation probability", "20 percent"]
            for term in terms { XCTAssertTrue(label.localizedCaseInsensitiveContains(term), "\(id): \(label)") }
            if id == 0 {
                XCTAssertTrue(label.localizedCaseInsensitiveContains(language == "ja" ? "今日" : "today"), label)
            }
        }
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }

    func testBeginningCollectionGuideJapaneseMaximum() { checkBeginningCollectionGuide(language: "ja") }
    func testBeginningCollectionGuideEnglishMaximum() { checkBeginningCollectionGuide(language: "en") }

    private func checkBeginningCollectionGuide(language: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch(); defer { app.terminate() }
        let collection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", language == "ja" ? "空玉コレクションを開く" : "Open the sky collection")).firstMatch
        XCTAssertTrue(collection.waitForExistence(timeout: 15))
        collection.tap()
        let scroll = app.scrollViews["orb.collection.content"]
        let title = language == "ja" ? "空玉が集まりはじめました" : "Your sky collection has begun"
        let disclosure = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        for _ in 0..<15 where !disclosure.isHittable { scroll.swipeUp() }
        XCTAssertTrue(disclosure.isHittable)
        let milestone = language == "ja" ? "7日目の玉は水晶" : "seventh orb will be crystal"
        XCTAssertTrue(disclosure.label.contains(milestone), disclosure.label)
        disclosure.tap()
        let detail = app.staticTexts[language == "ja" ? "今日の予報が揃わないときは、空玉の記録を待ちます。すでに残した今日の空玉は、そのままです。" : "If today's forecast is incomplete, the orb will wait. Any orb already saved for today stays as it is."]
        for _ in 0..<15 where !detail.isHittable { scroll.swipeUp() }
        XCTAssertTrue(detail.isHittable)
        let back = app.buttons[language == "ja" ? "天気に戻る" : "Back to weather"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 10))
    }

    func testEmptyCollectionGuideJapaneseMaximum() throws { try checkEmptyCollectionGuide(language: "ja") }
    func testEmptyCollectionGuideEnglishMaximum() throws { try checkEmptyCollectionGuide(language: "en") }

    private func checkEmptyCollectionGuide(language: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAEmptyCollection", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch(); defer { app.terminate() }
        let collection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", language == "ja" ? "空玉コレクションを開く" : "Open the sky collection")).firstMatch
        XCTAssertTrue(collection.waitForExistence(timeout: 15))
        collection.tap()
        let text = language == "ja" ? "今日の予報が揃わないときは、空玉の記録を待ちます。すでに残した今日の空玉は、そのままです。" : "If today's forecast is incomplete, the orb will wait. Any orb already saved for today stays as it is."
        let guide = app.staticTexts[text]
        let scroll = app.scrollViews["orb.collection.content"]
        let milestone = app.staticTexts[language == "ja"
            ? "空玉を7日連続で集めると、7日目の玉は水晶になります。"
            : "Collect a sky orb seven days in a row and your seventh orb will be crystal."]
        for _ in 0..<8 where !milestone.isHittable { scroll.swipeUp() }
        XCTAssertTrue(milestone.isHittable)
        for _ in 0..<14 where !guide.isHittable { scroll.swipeUp() }
        XCTAssertTrue(guide.isHittable)
        XCTAssertTrue(app.buttons["orb.collection.close"].exists)
        try app.performAccessibilityAudit(for: .textClipped)
        let back = app.buttons[language == "ja" ? "天気に戻る" : "Back to weather"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["orb.collection.close"].exists)
    }

    func testMissingHourNoticeJapanese() throws { try checkMissingHourNotice(language: "ja") }
    func testMissingHourNoticeEnglish() throws { try checkMissingHourNotice(language: "en") }
    func testMissingFirstHourNotice() { checkBoundaryHourNotice(flag: "-SoradamaQAMissingFirstHour") }
    func testMissingLastHourNotice() { checkBoundaryHourNotice(flag: "-SoradamaQAMissingLastHour") }

    private func checkBoundaryHourNotice(flag: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", flag, "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); defer { app.terminate() }
        let scroll = app.scrollViews["weather.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        let notice = app.staticTexts["weather.hourly.missingHours"]
        for _ in 0..<15 where !notice.isHittable { scroll.swipeUp() }
        XCTAssertTrue(notice.isHittable)
    }

    private func checkMissingHourNotice(language: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAMissingHour", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        if ProcessInfo.processInfo.environment["SORADAMA_COMPACT_QA"] == "1" { app.launchArguments.append("-SoradamaQACompactWidth") }
        app.launch(); defer { app.terminate() }
        let scroll = app.scrollViews["weather.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["SORADAMA_COMPACT_QA"] == "1" { XCTAssertLessThanOrEqual(scroll.frame.width, 321) }
        let notice = app.staticTexts["weather.hourly.missingHours"]
        for _ in 0..<20 where !notice.isHittable { scroll.swipeUp() }
        XCTAssertTrue(notice.isHittable)
        XCTAssertEqual(notice.label, language == "ja" ? "一部の時間帯の予報がありません" : "Some hourly forecasts are unavailable.")
        XCTAssertFalse(app.otherElements["weather.hourly.hour.2"].exists)
        XCTAssertTrue(app.otherElements["weather.hourly.hour.3"].exists)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .trait])
    }

    func testUnknownDaylightJapanese() { checkUnknownDaylight(language: "ja", maximum: false) }
    func testUnknownDaylightEnglishMaximum() { checkUnknownDaylight(language: "en", maximum: true) }
    func testAllUnknownDaylightJapaneseMaximum() throws { try checkAllUnknownDaylight(language: "ja") }
    func testAllUnknownDaylightEnglishMaximum() throws { try checkAllUnknownDaylight(language: "en") }

    private func checkAllUnknownDaylight(language: String) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAAllUnknownDaylight", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch(); defer { app.terminate() }
        let scroll = app.scrollViews["weather.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        let notice = app.staticTexts["weather.hourly.unknownDaylight"]
        for _ in 0..<20 where !notice.isHittable { scroll.swipeUp() }
        XCTAssertTrue(notice.isHittable)
        XCTAssertEqual(notice.label, language == "ja" ? "昼夜を確認できない時間帯は表示していません" : "Hours without day or night information are hidden.")
        let unavailable = app.staticTexts[language == "ja" ? "表示できる時間別予報がありません" : "No hourly forecast available"]
        for _ in 0..<4 where !unavailable.isHittable { scroll.swipeUp() }
        XCTAssertTrue(unavailable.isHittable)
        XCTAssertFalse(app.otherElements["weather.hourly.hour.1"].exists)
        try app.performAccessibilityAudit(for: .textClipped)
    }

    private func checkUnknownDaylight(language: String, maximum: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAUnknownDaylight", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        let scroll = app.scrollViews["weather.content"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        let notice = app.staticTexts["weather.hourly.unknownDaylight"]
        for _ in 0..<15 where !notice.isHittable { scroll.swipeUp() }
        XCTAssertTrue(notice.isHittable)
        XCTAssertEqual(notice.label, language == "ja" ? "昼夜を確認できない時間帯は表示していません" : "Hours without day or night information are hidden.")
        XCTAssertFalse(app.otherElements["weather.hourly.hour.1"].exists)
        XCTAssertTrue(app.otherElements["weather.hourly.hour.2"].exists)
    }

    func testIsolatedWeatherAccessibilityAudit() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 15))
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait])
    }

    func testIsolatedWeatherTextClippingAudit() throws {
        try auditIsolatedWeatherText(language: "ja", maximum: false)
    }

    func testIsolatedWeatherTextClippingEnglishMaximum() throws {
        try auditIsolatedWeatherText(language: "en", maximum: true)
    }

    func testIsolatedWeatherContrastAudit() throws {
        // Diagnostic only: SwiftUI's translucent backgrounds can produce audit findings
        // that require inspection of the attached screenshots.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_CONTRAST_AUDIT"] == "1", "Run explicitly to inspect contrast findings")
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        if ProcessInfo.processInfo.environment["SORADAMA_CONTRAST_NIGHT"] == "1" {
            app.launchArguments.append("-SoradamaQANightSky")
        }
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["SORADAMA_CONTRAST_SCROLL"] == "1" {
            let scroll = app.scrollViews["weather.content"]
            let heading = app.staticTexts["時間ごとの予報"]
            let visible = app.frame.insetBy(dx: 0, dy: 90)
            for _ in 0..<12 {
                if heading.exists && visible.contains(heading.frame) { break }
                scroll.swipeUp()
            }
            XCTAssertTrue(heading.exists && visible.contains(heading.frame), "Hourly heading was not fully visible")
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "hourly-contrast-position"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
        try app.performAccessibilityAudit(for: .contrast)
    }

    private func auditIsolatedWeatherText(language: String, maximum: Bool) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 15))
        try app.performAccessibilityAudit(for: .textClipped)
    }

    func testIsolatedCitySearchAccessibilityAudit() throws {
        try auditIsolatedCitySearch(language: "ja", maximum: false)
    }

    func testIsolatedCitySearchAccessibilityEnglishMaximum() throws {
        try auditIsolatedCitySearch(language: "en", maximum: true)
    }

    private func auditIsolatedCitySearch(language: String, maximum: Bool) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        let search = app.buttons[language == "ja" ? "都市を検索" : "Search cities"]
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait])
    }

    func testIsolatedSearchFailureAndRetry() {
        checkIsolatedSearchFailureAndRetry(language: "ja", maximum: false)
    }

    func testIsolatedSearchFailureAndRetryEnglishMaximum() {
        checkIsolatedSearchFailureAndRetry(language: "en", maximum: true)
    }

    private func checkIsolatedSearchFailureAndRetry(language: String, maximum: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQASearchRetry", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        let search = app.buttons[language == "ja" ? "都市を検索" : "Search cities"]
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("TestCity\n")
        let retry = app.buttons[language == "ja" ? "再試行" : "Try again"]
        for _ in 0..<8 where !retry.exists { app.swipeUp() }
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        for _ in 0..<6 where !retry.isHittable { app.swipeUp() }
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        XCTAssertTrue(app.buttons["citySearch.result.900001"].waitForExistence(timeout: 10))
        app.buttons[language == "ja" ? "閉じる" : "Close"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch.waitForExistence(timeout: 10))
    }

    func testIsolatedSearchDoesNotUseNetwork() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); defer { app.terminate() }
        let searchButton = app.buttons["都市を検索"].firstMatch
        XCTAssertTrue(searchButton.waitForExistence(timeout: 15))
        searchButton.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Osaka\n")
        let empty = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "見つかりませんでした")).firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        // iOS can expose the same close control without its custom identifier
        // while the search field is active; its accessible label remains stable.
        let close = app.buttons["閉じる"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch.waitForExistence(timeout: 10))
    }

    func testIsolatedUnitSelectionUpdatesWeather() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); defer { app.terminate() }
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        XCTAssertTrue(header.label.contains("16"), header.label)
        app.buttons["設定"].tap()
        let units = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "単位")).firstMatch
        XCTAssertTrue(units.waitForExistence(timeout: 10))
        units.tap()
        let fahrenheit = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "°F")).firstMatch
        XCTAssertTrue(fahrenheit.waitForExistence(timeout: 10))
        fahrenheit.tap()
        app.buttons["閉じる"].firstMatch.tap()
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertTrue(header.label.contains("61"), header.label)
    }

    func testIsolatedBackupExporterCanBeCancelled() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); defer { app.terminate() }
        let settings = app.buttons["設定"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let backup = app.buttons["空玉をバックアップ"]
        XCTAssertTrue(backup.waitForExistence(timeout: 10))
        backup.tap()
        let cancel = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["キャンセル", "Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        cancel.tap()
        XCTAssertTrue(backup.waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts["空玉バックアップ"].exists)
    }

    func testIsolatedCollectionOpensMonthSummary() {
        checkIsolatedMonthSummary(language: "ja", fahrenheit: false)
    }

    func testIsolatedMonthSummaryUsesFahrenheit() {
        checkIsolatedMonthSummary(language: "en", fahrenheit: true)
    }

    private func checkIsolatedMonthSummary(language: String, fahrenheit: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if fahrenheit { app.launchArguments.append("-SoradamaQAFahrenheit") }
        app.launch(); defer { app.terminate() }
        let collection = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", language == "ja" ? "空玉コレクションを開く" : "Open the sky collection")).firstMatch
        XCTAssertTrue(collection.waitForExistence(timeout: 15))
        collection.tap()
        let summaryButton = app.buttons[language == "ja" ? "この月をふりかえる" : "Look back on this month"]
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<8 where !summaryButton.isHittable { scroll.swipeUp() }
        XCTAssertTrue(summaryButton.isHittable)
        summaryButton.tap()
        let summary = app.scrollViews["month.summary.content"]
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        let firstSky = language == "ja" ? "この月、最初に集めた空です" : "Your first sky of the month"
        XCTAssertTrue(summary.staticTexts[firstSky].exists)
        let comparison = language == "ja" ? "いちばん暑かった" : "The hottest day"
        XCTAssertFalse(summary.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", comparison)).firstMatch.exists)
        XCTAssertTrue(summary.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fahrenheit ? "52°" : "11°")).firstMatch.exists)
        XCTAssertTrue(summary.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", fahrenheit ? "68°" : "20°")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "first-sky-of-month-\(language)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testRainAlertWindowAndLocationRetry() throws {
        try checkRainAlertLocation(maximum: false)
    }

    func testRainLocationLargestText() throws {
        try checkRainAlertLocation(maximum: true)
    }

    private func checkRainAlertLocation(maximum: Bool) throws {
        continueAfterFailure = false
        for language in ["ja", "en"] {
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAForegroundLocation",
                                   "-SoradamaQARainChanges", "-SoradamaQALaterProbability", "-SoradamaQARainAlerts",
                                   "-SoradamaQALocationFailure", "-AppleLanguages", "(\(language))",
                                   "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
            if maximum {
                app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            }
            app.launch()
            defer { app.terminate() }
            func capture(_ name: String) {
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "\(language)-\(maximum ? "max-" : "")\(name)"
                shot.lifetime = .keepAlways
                add(shot)
            }
            let window = app.staticTexts["weather.rainWindow"]
            XCTAssertTrue(window.waitForExistence(timeout: 25))
            XCTAssertTrue(window.label.contains(language == "ja" ? "雨通知の対象" : "Rain alert"), window.label)
            XCTAssertTrue(window.label.contains("80%"), window.label)
            capture("rain")
            let scroll = app.scrollViews["weather.content"]
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
            start.press(forDuration: 0.1, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88)))
            let retry = app.buttons["weather.retryLocation"]
            XCTAssertTrue(retry.waitForExistence(timeout: 18))
            XCTAssertFalse(window.exists)
            XCTAssertTrue(retry.isHittable)
            capture("paused")
            retry.tap()
            let moved = app.buttons.matching(identifier: "weather.choosePlace")
                .matching(NSPredicate(format: "label CONTAINS %@", "QA Harbor")).firstMatch
            XCTAssertTrue(moved.waitForExistence(timeout: 20))
            XCTAssertTrue(moved.label.contains(language == "ja" ? "確認" : "Located"), moved.label)
            XCTAssertFalse(retry.exists)
            capture("recovered")
            try app.performAccessibilityAudit(for: .sufficientElementDescription)
            // AccessibilityAuditTests と同様、文字切れの警告は最大文字の画像と照合する。
            var issues: [XCUIAccessibilityAuditIssue] = []
            try app.performAccessibilityAudit(for: .textClipped) { issue in
                issues.append(issue)
                return true
            }
            for issue in issues {
                let element = issue.element
                print("LOCATION_AUDIT \(issue.detailedDescription) id=\(element?.identifier ?? "") label=\(element?.label ?? "") frame=\(String(describing: element?.frame))")
            }
            XCTAssertTrue(moved.isHittable)
            XCTAssertTrue(app.frame.contains(moved.frame))
        }
    }

    func testPullToRefreshResolvesVisibleLocation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAForegroundLocation",
                               "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        defer { app.terminate() }
        let place = app.buttons["weather.choosePlace"]
        XCTAssertTrue(place.waitForExistence(timeout: 15))
        XCTAssertTrue(place.label.contains("上越市"))
        let scroll = app.scrollViews["weather.content"]
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.88))
        start.press(forDuration: 0.1, thenDragTo: end)
        let moved = NSPredicate(format: "label CONTAINS %@", "QA Harbor")
        XCTAssertTrue(app.buttons.matching(moved).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.otherElements["weather.header"].label.contains("20°"))
    }

    func testHighComparisonAndTipInBothLanguages() throws {
        for lang in ["ja", "en"] {
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQACompareHigh", "-SoradamaQAWinterWeather", "clear",
                                   "-SoradamaQAZeroRain", "-AppleLanguages", "(\(lang))", "-AppleLocale", lang == "ja" ? "ja_JP" : "en_US"]
            if lang == "en" { app.launchArguments += ["-SoradamaQAFahrenheit", "-SoradamaQACompactWidth"] }
            app.launch()
            defer { app.terminate() }
            let header = app.otherElements["weather.header"]
            XCTAssertTrue(header.waitForExistence(timeout: 15))
            XCTAssertTrue(header.label.contains(lang == "ja" ? "最高は昨日より5°低め" : "High 9° below yesterday’s"), header.label)
            XCTAssertTrue(header.label.contains(lang == "ja" ? "首元まで暖かく" : "A scarf"), header.label)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "\(lang)-high-comparison"
            shot.lifetime = .keepAlways
            add(shot)
            try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription])
        }
    }

    func testComparisonRemainsReadableAfterScrollingAtMaximumType() {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQACompareHigh", "-SoradamaQAWinterWeather", "clear",
                               "-SoradamaQAZeroRain", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        defer { app.terminate() }
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        let scroll = app.scrollViews["weather.content"]
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.76))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.40))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .init(rawValue: 230), thenHoldForDuration: 0.3)
        XCTAssertTrue(header.label.contains("最高は昨日より5°低め"))
        XCTAssertTrue(header.label.contains("首元まで暖かく"))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "high-scrolled"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testReturningFromBackgroundUpdatesVisibleCurrentPlace() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAForegroundLocation",
                               "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch()
        defer { app.terminate() }
        let place = app.buttons["weather.choosePlace"]
        XCTAssertTrue(place.waitForExistence(timeout: 15))
        XCTAssertTrue(place.label.contains("上越市"), place.label)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        app.activate()
        let moved = app.buttons.matching(identifier: "weather.choosePlace")
            .matching(NSPredicate(format: "label CONTAINS %@", "QA Harbor")).firstMatch
        XCTAssertTrue(moved.waitForExistence(timeout: 15))
        XCTAssertTrue(moved.label.contains("現在地") && moved.label.contains("確認"), moved.label)
        let summary = app.otherElements["weather.header"].label
        XCTAssertTrue(summary.contains("QA Harbor") && summary.contains("20°"), summary)
    }

    func testForecastPlaceControlOpensAndClosesPicker() {
        continueAfterFailure = false
        for (language, maximum) in [("ja", false), ("en", true)] {
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))",
                                   "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
            if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
            app.launch()
            let place = app.buttons["weather.choosePlace"]
            XCTAssertTrue(place.waitForExistence(timeout: 15))
            XCTAssertTrue(place.isHittable)
            let label = place.label
            XCTAssertTrue(label.contains(language == "ja" ? "上越市" : "Joetsu"), label)
            let stamp = app.staticTexts["weather.dataTimeStamp"]
            XCTAssertTrue(stamp.isHittable)
            // ViewThatFits は幅に余裕があるときだけ地名の右に日時を置く。
            XCTAssertFalse(stamp.frame.intersects(place.frame))
            if maximum {
                XCTAssertGreaterThanOrEqual(stamp.frame.minY, place.frame.maxY - 1)
            } else {
                XCTAssertTrue(stamp.frame.minX >= place.frame.maxX || stamp.frame.minY >= place.frame.maxY)
            }
            XCTAssertTrue(app.frame.contains(stamp.frame))
            XCTAssertLessThanOrEqual(stamp.frame.maxY, app.frame.maxY)
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.name = "forecast-location-\(language)"
            capture.lifetime = .keepAlways
            add(capture)
            place.tap()
            let close = app.buttons["citySearch.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            close.tap()
            XCTAssertTrue(place.waitForExistence(timeout: 10))
            XCTAssertEqual(place.label, label)
            app.terminate()
        }
    }

    func testSearchDismissalKeepsWeatherSummary() {
        continueAfterFailure = false
        for (language, maximum) in [("ja", false), ("ja", true), ("en", false), ("en", true)] {
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))",
                                   "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
            if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
            app.launch()
            let summary = app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch
            XCTAssertTrue(summary.waitForExistence(timeout: 15))
            let search = app.buttons[language == "ja" ? "都市を検索" : "Search cities"].firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            XCTAssertTrue(search.isHittable, "\(language), maximum=\(maximum)")
            search.tap()
            XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 10))
            let close = app.descendants(matching: .any).matching(identifier: "citySearch.close").firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            XCTAssertTrue(close.isHittable, "\(language), maximum=\(maximum)")
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 10))
            XCTAssertTrue(summary.waitForExistence(timeout: 10))
            XCTAssertTrue(summary.label.contains("40"), summary.label)
            XCTAssertTrue(app.otherElements["weather.header"].label.contains(language == "ja" ? "上越市" : "Joetsu"))
            app.terminate()
        }
    }

    func testCollectionNavigationKeepsSummaryAvailable() {
        continueAfterFailure = false
        for (language, maximum) in [("ja", false), ("ja", true), ("en", false), ("en", true)] {
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))",
                                   "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
            if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
            app.launch()
            let summary = app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch
            XCTAssertTrue(summary.waitForExistence(timeout: 15))
            let collection = app.buttons.matching(NSPredicate(
                format: "label BEGINSWITH %@", language == "ja" ? "空玉コレクションを開く" : "Open the sky collection"
            )).firstMatch
            XCTAssertTrue(collection.waitForExistence(timeout: 10))
            XCTAssertTrue(collection.isHittable, "\(language), maximum=\(maximum)")
            collection.tap()
            let close = app.buttons["orb.collection.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            let dateFormatter = DateFormatter()
            dateFormatter.calendar = Calendar(identifier: .gregorian)
            dateFormatter.locale = Locale(identifier: "en_US_POSIX")
            dateFormatter.dateFormat = "yyyy-MM-dd"
            let today = dateFormatter.string(from: Date())
            let recordedOrb = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", today)).firstMatch
            let collectionScroll = app.scrollViews.firstMatch
            for _ in 0..<10 where !recordedOrb.exists { collectionScroll.swipeUp() }
            XCTAssertTrue(recordedOrb.waitForExistence(timeout: 10), "The isolated collection must show the fixture orb")
            for _ in 0..<10 where !recordedOrb.isHittable { collectionScroll.swipeUp() }
            XCTAssertTrue(recordedOrb.isHittable)
            recordedOrb.tap()
            let humidity = app.descendants(matching: .any)["orb.detail.humidity"].firstMatch
            let probability = app.descendants(matching: .any)["orb.detail.precipitation"].firstMatch
            XCTAssertTrue(humidity.waitForExistence(timeout: 10))
            XCTAssertEqual(humidity.label, language == "ja" ? "記録時の湿度" : "Humidity at recording")
            XCTAssertEqual(humidity.value as? String, "60%")
            XCTAssertEqual(probability.label, language == "ja" ? "一日の最大降水確率" : "Day’s highest chance of rain or snow")
            XCTAssertEqual(probability.value as? String, "20%")
            let detail = app.scrollViews["orb.detail.scroll"].firstMatch
            if detail.exists {
                let visible = detail.frame.intersection(app.frame)
                for _ in 0..<10 where !visible.contains(probability.frame) {
                    let startY = probability.frame.maxY > visible.maxY ? 0.75 : 0.45
                    let endY = startY > 0.5 ? 0.45 : 0.75
                    detail.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: startY))
                        .press(forDuration: 0.05, thenDragTo: detail.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: endY)))
                }
                XCTAssertTrue(visible.contains(probability.frame), probability.debugDescription)
            }
            XCTAssertTrue(probability.isHittable)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "orb-detail-\(language)-\(maximum ? "maximum" : "standard")"
            attachment.lifetime = .keepAlways
            add(attachment)
            let dismiss = app.buttons["orb.detail.close"]
            for _ in 0..<8 where detail.exists && !dismiss.isHittable { detail.swipeUp() }
            XCTAssertTrue(dismiss.isHittable)
            dismiss.tap()
            XCTAssertTrue(dismiss.waitForNonExistence(timeout: 10))
            XCTAssertTrue(close.isHittable, "\(language), maximum=\(maximum)")
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 10))
            XCTAssertTrue(summary.waitForExistence(timeout: 10))
            XCTAssertTrue(summary.label.contains("40"), summary.label)
            app.terminate()
        }
    }

    func testSummaryAndMissingDataInJapaneseAndEnglish() {
        continueAfterFailure = false
        for (language, maximum, missing) in [("ja", false, false), ("ja", true, true), ("ja", true, false),
                                              ("en", false, true), ("en", true, true), ("en", false, false), ("en", true, false)] {
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAPresentation", "-AppleLanguages", "(\(language))",
                                   "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
            if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
            if missing { app.launchArguments.append("-SoradamaQAIncompleteRain") }
            app.launch()
            let summary = app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch
            XCTAssertTrue(summary.waitForExistence(timeout: 15), language)
            let expected = missing ? (language == "ja" ? "今後10時間の最大降水確率は不明" : "10-hour maximum unavailable") : "40"
            XCTAssertTrue(summary.label.localizedCaseInsensitiveContains(expected), summary.label)
            let peak = language == "ja" ? "最初のピーク" : "First peak"
            XCTAssertEqual(summary.label.contains(peak), !missing, summary.label)
            if !missing {
                XCTAssertTrue(summary.label.contains(language == "ja" ? "〜" : " to "), summary.label)
            }
            if language == "en" && !missing { XCTAssertTrue(summary.label.contains("precipitation"), summary.label) }
            let content = app.scrollViews["weather.content"]
            for _ in 0..<8 where !summary.isHittable { content.swipeUp() }
            XCTAssertTrue(summary.isHittable)
            if maximum && !missing {
                // A hittable card can still have its timing line below the viewport.
                let bottom = content.frame.intersection(app.frame).maxY
                let start = content.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                for _ in 0..<4 where summary.frame.maxY > bottom {
                    let distance = min(summary.frame.maxY - bottom + 16, content.frame.height * 0.35)
                    start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)))
                }
                XCTAssertLessThanOrEqual(summary.frame.maxY, bottom)
            }
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "quick-rain-\(language)-\(maximum ? "max" : "standard")"
            shot.lifetime = .keepAlways
            add(shot)
            app.terminate()
        }
    }

    func testRainWithZeroProbabilityStillAdvisesRainGear() {
        continueAfterFailure = false
        for language in ["ja", "en"] {
            let app = XCUIApplication()
            let japanese = language == "ja"
            app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAWinterWeather", "rain",
                                   "-SoradamaQAZeroRain", "-AppleLanguages", "(\(language))",
                                   "-AppleLocale", japanese ? "ja_JP" : "en_US"]
            if !japanese {
                app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            }
            app.launch()
            defer { app.terminate() }
            for id in ["weather.quickRainSummary", "weather.details.umbrellaValue"] {
                let card = app.descendants(matching: .any).matching(identifier: id).firstMatch
                XCTAssertTrue(card.waitForExistence(timeout: 15), id)
                XCTAssertTrue(card.label.contains(japanese ? "雨の予報。傘を忘れずに" : "Rain forecast. Take an umbrella."), card.label)
                XCTAssertTrue(card.label.contains(japanese ? "率0パーセント" : ": 0 percent"), card.label)
            }
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "rain-zero-\(language)"
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    func testZeroRainIsNotMissingJapaneseAndEnglish() {
        for language in ["ja", "en"] {
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAZeroRain", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
            app.launch()
            let summary = app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch
            XCTAssertTrue(summary.waitForExistence(timeout: 15))
            XCTAssertTrue(summary.label.contains("0"), summary.label)
            XCTAssertFalse(summary.label.localizedCaseInsensitiveContains(language == "ja" ? "ピーク" : "peak"), summary.label)
            XCTAssertFalse(summary.label.localizedCaseInsensitiveContains(language == "ja" ? "情報なし" : "unavailable"), summary.label)
            app.terminate()
        }
    }
}

@MainActor final class WeatherHeaderTimelineUITests: XCTestCase {
    func testRainMessageUpdatesAsTimePasses() { verifyRainMessage(language: "ja", maximum: false) }
    func testEnglishMaximumRainMessageUpdatesAsTimePasses() { verifyRainMessage(language: "en", maximum: true) }

    private func verifyRainMessage(language: String, maximum: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQARainBoundary",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        defer { app.terminate() }
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        let summary = app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch
        let details = app.descendants(matching: .any).matching(identifier: "weather.details.umbrellaValue").firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertTrue(details.waitForExistence(timeout: 10))
        let high = language == "ja" ? "80パーセント" : "80 percent"
        let low = language == "ja" ? "率0パーセント" : ": 0 percent"
        XCTAssertTrue(summary.label.contains(high), summary.label)
        XCTAssertTrue(details.label.contains(high), details.label)
        let weatherLabel = partlyCloudyQAHeader(language: language)
        XCTAssertEqual(header.label, weatherLabel)

        let dryLines = language == "ja"
            ? ["雲がゆっくり流れています", "晴れと雲が入りまじる空", "今日の玉、少しふわふわです"]
            : ["Clouds are drifting by slowly", "Sunshine and clouds share the sky", "Today's orb is a little fluffy"]
        let afterRain = NSPredicate { _, _ in
            let label = header.label
            return summary.label.contains(low) && details.label.contains(low)
                && label.hasPrefix(weatherLabel) && dryLines.contains(where: { label.contains($0) })
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: afterRain, object: nil)], timeout: 100),
                       .completed, [header.label, summary.label, details.label].joined(separator: " | "))
    }
}

@MainActor final class HourlyMissingTemperatureUITests: XCTestCase {
    func testValidHourlyTemperaturesDoNotShowMissingNotice() {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAPresentation"]
        app.launch()
        defer { app.terminate() }
        let row = app.descendants(matching: .any).matching(identifier: "weather.hourly.hour.1").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["weather.hourly.missingTemperature"].exists)
    }

    func testMissingTemperatureAccessibilityInJapaneseAndEnglish() {
        continueAfterFailure = false
        for (language, locale, expected, maximum) in [("ja", "ja_JP", "気温の情報なし", false),
                                                       ("ja", "ja_JP", "気温の情報なし", true),
                                                       ("en", "en_US", "Temperature unavailable", false),
                                                       ("en", "en_US", "Temperature unavailable", true)] {
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAPresentation", "-SoradamaQAMissingHourlyTemperature",
                                   "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
            if maximum {
                app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            }
            app.launch()
            let row = app.descendants(matching: .any).matching(identifier: "weather.hourly.hour.1").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 15), language)
            XCTAssertTrue(row.label.contains(expected), "\(language): \(row.label)")
            XCTAssertFalse(row.label.contains("--°"), "\(language): \(row.label)")
            let notice = app.staticTexts["weather.hourly.missingTemperature"]
            XCTAssertTrue(notice.exists, "\(language), maximum=\(maximum)")
            XCTAssertEqual(notice.label, expected)
            let content = app.scrollViews["weather.content"]
            let visibleBounds = app.frame.insetBy(dx: 0, dy: 80)
            for _ in 0..<12 {
                if row.isHittable && visibleBounds.contains(row.frame) { break }
                content.swipeUp()
            }
            XCTAssertTrue(row.isHittable && visibleBounds.contains(row.frame), "\(language), maximum=\(maximum)")
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "missing-temperature-\(language)-\(maximum ? "maximum" : "standard")"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            for _ in 0..<8 {
                if notice.isHittable && visibleBounds.contains(notice.frame) { break }
                content.swipeUp()
            }
            XCTAssertTrue(notice.isHittable && visibleBounds.contains(notice.frame), "\(language), maximum=\(maximum)")
            let noticeShot = XCTAttachment(screenshot: app.screenshot())
            noticeShot.name = "missing-temperature-notice-\(language)-\(maximum ? "maximum" : "standard")"
            noticeShot.lifetime = .keepAlways
            add(noticeShot)
            app.terminate()
        }
    }
}

@MainActor final class WeatherFailureIsolatedTests: XCTestCase {
    func testOldResponseJapaneseMaximum() throws { try checkOldResponse(language: "ja") }
    func testOldResponseEnglishMaximum() throws { try checkOldResponse(language: "en") }

    private func checkOldResponse(language: String) throws {
        continueAfterFailure = false
        for saved in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAOldResponse", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            if saved { app.launchArguments.append("-SoradamaQASavedWeather") }
            app.launch(); defer { app.terminate() }
            let expected = language == "ja" ? "取得した天気が古いため" : "The weather data is too old"
            let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", expected)).firstMatch
            XCTAssertTrue(message.waitForExistence(timeout: 15))
            let retry = app.buttons[saved ? "weather.savedDataNotice" : "weather.retry"]
            for _ in 0..<12 where !retry.isHittable { app.swipeUp() }
            XCTAssertTrue(retry.isHittable)
            try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .textClipped])
            retry.tap()
            XCTAssertEqual(app.staticTexts["qa.weatherFailure.retryCount"].label, "1")
        }
    }
    func testFailureAccessibilityJapanese() throws { try auditFailure(language: "ja", maximum: false) }
    func testFailureAccessibilityEnglishMaximum() throws { try auditFailure(language: "en", maximum: true) }

    private func auditFailure(language: String, maximum: Bool) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["weather.retry"].waitForExistence(timeout: 15))
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait, .textClipped])
    }

    func testJapaneseStandard() { check(language: "ja", maximum: false) }
    func testJapaneseMaximum() { check(language: "ja", maximum: true) }
    func testEnglishStandard() { check(language: "en", maximum: false) }
    func testEnglishMaximum() { check(language: "en", maximum: true) }

    private func check(language: String, maximum: Bool) {
        continueAfterFailure = false
        for saved in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-SoradamaQAWeatherFailure", "-AppleLanguages", "(\(language))",
                                   "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
            if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
            if saved { app.launchArguments.append("-SoradamaQASavedWeather") }
            app.launch()
            let counter = app.staticTexts["qa.weatherFailure.retryCount"]
            XCTAssertTrue(counter.waitForExistence(timeout: 15))
            XCTAssertEqual(counter.label, "0")
            // The enclosing banner's identifier is inherited by its button in SwiftUI's accessibility tree.
            let retry = app.buttons[saved ? "weather.savedDataNotice" : "weather.retry"]
            for _ in 0..<12 {
                if retry.exists && retry.isHittable { break }
                app.swipeUp()
            }
            if !(retry.exists && retry.isHittable) {
                let hierarchy = XCTAttachment(string: app.debugDescription)
                hierarchy.name = "weather-failure-hierarchy"
                hierarchy.lifetime = .keepAlways
                add(hierarchy)
                let screen = XCTAttachment(screenshot: app.screenshot())
                screen.name = "weather-failure-missing-retry"
                screen.lifetime = .keepAlways
                add(screen)
            }
            XCTAssertTrue(retry.exists && retry.isHittable, "\(language) saved=\(saved) maximum=\(maximum)")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "weather-failure-\(language)-\(maximum)-saved-\(saved)"
            shot.lifetime = .keepAlways
            add(shot)
            retry.tap()
            XCTAssertEqual(counter.label, "1")
            app.terminate()
        }
    }
}

@MainActor final class WeatherRecoveryIntegrationUITests: XCTestCase {
    func testInvalidTimeZoneWithSavedWeatherJapanese() { checkInvalidTimeZone(language: "ja", noCache: false) }
    func testInvalidTimeZoneWithoutSavedWeatherEnglishMaximum() { checkInvalidTimeZone(language: "en", noCache: true) }

    private func checkInvalidTimeZone(language: String, noCache: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAIntegratedRecovery", "-SoradamaQAInvalidTimeZone", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if noCache { app.launchArguments += ["-SoradamaQANoCachedWeather", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        let orb = app.descendants(matching: .any)["weather.forecastOrb"]
        let retry: XCUIElement
        if noCache {
            retry = app.buttons["weather.retry"]
            XCTAssertTrue(retry.waitForExistence(timeout: 15))
            XCTAssertFalse(app.otherElements["weather.header"].exists)
            XCTAssertFalse(orb.exists)
        } else {
            let notice = app.staticTexts["weather.savedDataNotice"]
            XCTAssertTrue(notice.waitForExistence(timeout: 15))
            XCTAssertTrue(app.otherElements["weather.header"].label.contains("12"))
            XCTAssertTrue(orb.label.contains("くもり"), orb.label)
            retry = app.buttons["weather.savedDataNotice"]
        }
        for _ in 0..<12 where !retry.isHittable { app.swipeUp() }
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        let updated = NSPredicate(format: "label CONTAINS %@", "20")
        expectation(for: updated, evaluatedWith: header)
        waitForExpectations(timeout: 15)
        XCTAssertTrue(orb.label.contains(language == "ja" ? "晴れ" : "Clear"), orb.label)
        XCTAssertFalse(app.staticTexts["weather.savedDataNotice"].exists)
    }
    func testExpiredCacheRetryFailureThenRecovery() { checkExpiredCacheRetryFailureThenRecovery(englishMaximum: false) }
    func testExpiredCacheRetryFailureThenRecoveryEnglishMaximum() { checkExpiredCacheRetryFailureThenRecovery(englishMaximum: true) }

    private func checkExpiredCacheRetryFailureThenRecovery(englishMaximum: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAIntegratedRecovery", "-SoradamaQAExpiringWeather", "-SoradamaQAOfflineRecovery", "-SoradamaQATwoOfflineAttempts", "-AppleLanguages", englishMaximum ? "(en)" : "(ja)", "-AppleLocale", englishMaximum ? "en_US" : "ja_JP"]
        if englishMaximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["weather.savedDataNotice"].waitForExistence(timeout: 10))
        let quickRain = app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch
        XCTAssertTrue(quickRain.waitForExistence(timeout: 10))
        let expired = englishMaximum ? "The saved weather is too old to display" : "保存済みの天気の表示期限が切れました"
        XCTAssertTrue(app.staticTexts[expired].waitForExistence(timeout: 25))
        XCTAssertFalse(quickRain.exists)
        let retry = app.buttons["weather.retry"]
        for _ in 0..<5 where !retry.isHittable { app.swipeUp() }
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        let offline = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", englishMaximum ? "You're offline" : "インターネットに接続されていません")).firstMatch
        XCTAssertTrue(offline.waitForExistence(timeout: 15))
        XCTAssertFalse(app.otherElements["weather.header"].exists)
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 20))
        XCTAssertTrue(header.label.contains("20"), header.label)
        XCTAssertTrue(quickRain.waitForExistence(timeout: 10))
        XCTAssertFalse(offline.exists)
    }
    func testFutureCurrentWeatherReappearsAtAllowedTimeWithoutNetwork() {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAIntegratedRecovery", "-SoradamaQAFutureFreshWeather", "-SoradamaQAFutureWeatherSettles", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); defer { app.terminate() }
        let mismatch = app.staticTexts["天気の時刻を確認してください"]
        XCTAssertTrue(mismatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.otherElements["weather.header"].exists)
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 20))
        XCTAssertTrue(header.label.contains("12"), header.label)
        XCTAssertFalse(mismatch.exists)
        XCTAssertFalse(header.label.hasPrefix("保存済みの天気"), header.label)
    }
    func testFutureCacheReappearsAtAllowedTimeWithoutNetwork() {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAIntegratedRecovery", "-SoradamaQAFutureCachedWeather", "-SoradamaQAFutureWeatherSettles", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launch(); defer { app.terminate() }
        let mismatch = app.staticTexts["天気の時刻を確認してください"]
        XCTAssertTrue(mismatch.waitForExistence(timeout: 10))
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 20))
        XCTAssertTrue(header.label.contains("12"), header.label)
        XCTAssertFalse(mismatch.exists)
        XCTAssertTrue(header.label.hasPrefix("保存済みの天気"), header.label)
    }
    func testClockChangeNotificationRefreshesDisplay() {
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAIntegratedRecovery", "-SoradamaQAFutureCachedWeather", "-SoradamaQAClockNotification"]
        app.launch(); defer { app.terminate() }
        let revision = app.staticTexts["qa.clock.revision"]
        let change = app.buttons["qa.clock.change"]
        XCTAssertTrue(revision.waitForExistence(timeout: 15))
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        let previous = revision.label
        change.tap()
        let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", previous), object: revision)
        XCTAssertEqual(XCTWaiter.wait(for: [updated], timeout: 5), .completed)
    }
    func testFutureCachedWeatherJapanese() { checkFutureCache(language: "ja", maximum: false) }
    func testFutureCachedWeatherEnglishMaximum() { checkFutureCache(language: "en", maximum: true) }

    private func checkFutureCache(language: String, maximum: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAIntegratedRecovery", "-SoradamaQAFutureCachedWeather", "-SoradamaQAOfflineRecovery", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        let title = app.staticTexts[language == "ja" ? "天気の時刻を確認してください" : "Check the weather data time"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts[language == "ja" ? "保存済みの天気の表示期限が切れました" : "The saved weather is too old to display"].exists)
        XCTAssertFalse(app.otherElements["weather.header"].exists)
        let retry = app.buttons["weather.retry"]
        for _ in 0..<12 where !retry.isHittable { app.swipeUp() }
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        let offline = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", language == "ja" ? "インターネットに接続されていません" : "offline")).firstMatch
        XCTAssertTrue(offline.waitForExistence(timeout: 15))
        for _ in 0..<12 where !retry.isHittable { app.swipeUp() }
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 20))
        XCTAssertTrue(header.label.contains("20"), header.label)
    }

    func testCachedWeatherExpiresAndRecoversJapanese() { checkExpiry(language: "ja", maximum: false) }
    func testCachedWeatherExpiresAndRecoversJapaneseMaximum() { checkExpiry(language: "ja", maximum: true) }
    func testCachedWeatherExpiresAndRecoversEnglish() { checkExpiry(language: "en", maximum: false) }
    func testCachedWeatherExpiresAndRecoversEnglishMaximum() { checkExpiry(language: "en", maximum: true) }
    func testSharedSavedAtExpiresAndRecovers() { checkExpiry(language: "ja", maximum: false, savedAt: true) }
    func testFreshWeatherExpiresAndRecovers() { checkExpiry(language: "ja", maximum: false, fresh: true) }
    func testFreshWeatherExpiresAndRecoversEnglishMaximum() { checkExpiry(language: "en", maximum: true, fresh: true) }
    func testWallpaperOpenWhenCachedWeatherExpires() throws { try checkWallpaperExpiry(language: "ja", maximum: false, closeOnly: false) }
    func testWallpaperExpiryEnglishMaximum() throws { try checkWallpaperExpiry(language: "en", maximum: true, closeOnly: false) }
    func testWallpaperExpiryCanCloseJapaneseMaximum() throws { try checkWallpaperExpiry(language: "ja", maximum: true, closeOnly: true) }

    private func checkWallpaperExpiry(language: String, maximum: Bool, closeOnly: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAIntegratedRecovery", "-SoradamaQAExpiringWeather", "-SoradamaQAOfflineRecovery", "-SoradamaQAWallpaperExpiry", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["weather.savedDataNotice"].waitForExistence(timeout: 10))
        let open = app.buttons["qa.wallpaper.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let wallpaper = app.navigationBars[language == "ja" ? "今日の空を壁紙に" : "Today's sky as wallpaper"]
        XCTAssertTrue(wallpaper.waitForExistence(timeout: 10))
        let unavailable = app.staticTexts[language == "ja" ? "天気を取得できませんでした" : "Couldn't load the weather"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 25))
        XCTAssertFalse(wallpaper.exists)
        if closeOnly {
            let close = app.buttons[language == "ja" ? "閉じる" : "Close"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            close.tap()
            XCTAssertTrue(open.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts[language == "ja" ? "保存済みの天気の表示期限が切れました" : "The saved weather is too old to display"].waitForExistence(timeout: 10))
            return
        }
        let retry = try XCTUnwrap(app.buttons.matching(identifier: "weather.retry")
            .allElementsBoundByIndex.first(where: { $0.isHittable }))
        retry.tap()
        XCTAssertTrue(wallpaper.waitForExistence(timeout: 20))
        XCTAssertFalse(unavailable.exists)
        wallpaper.buttons[language == "ja" ? "閉じる" : "Close"].tap()
        XCTAssertTrue(app.otherElements["weather.header"].waitForExistence(timeout: 10))
    }
    func testJapaneseStandard() { check(language: "ja", maximum: false) }
    func testJapaneseMaximum() { check(language: "ja", maximum: true) }
    func testEnglishStandard() { check(language: "en", maximum: false) }
    func testEnglishMaximum() { check(language: "en", maximum: true) }
    func testJapaneseMaximumOfflineRecovery() { check(language: "ja", maximum: true, offline: true) }
    func testEnglishMaximumOfflineRecovery() { check(language: "en", maximum: true, offline: true) }
    func testJapaneseMaximumNoCacheRecovery() { checkNoCache(language: "ja", maximum: true) }
    func testEnglishMaximumNoCacheRecovery() { checkNoCache(language: "en", maximum: true) }
    func testJapaneseStandardNoCacheRecovery() { checkNoCache(language: "ja", maximum: false) }
    func testEnglishStandardNoCacheRecovery() { checkNoCache(language: "en", maximum: false) }

    private func checkExpiry(language: String, maximum: Bool, savedAt: Bool = false, fresh: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAIntegratedRecovery", "-SoradamaQAExpiringWeather", "-SoradamaQAOfflineRecovery", "-SoradamaQARecoveryDiagnostics", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        if savedAt { app.launchArguments.append("-SoradamaQAExpiringSavedAt") }
        if fresh { app.launchArguments.append("-SoradamaQAExpiringFreshWeather") }
        app.launch(); defer { app.terminate() }
        if !fresh { XCTAssertTrue(app.staticTexts["weather.savedDataNotice"].waitForExistence(timeout: 10)) }
        let quickRain = app.descendants(matching: .any)["weather.quickRainSummary"].firstMatch
        XCTAssertTrue(quickRain.waitForExistence(timeout: 10))
        if fresh { XCTAssertFalse(app.staticTexts["weather.savedDataNotice"].exists) }
        if savedAt {
            let before = XCTAttachment(screenshot: app.screenshot())
            before.name = "weather-background-before-expiry"
            before.lifetime = .keepAlways
            add(before)
        }
        let freshTitle = language == "ja" ? "天気の表示期限が切れました" : "The weather is too old to display"
        let savedTitle = language == "ja" ? "保存済みの天気の表示期限が切れました" : "The saved weather is too old to display"
        let expired = app.staticTexts[fresh ? freshTitle : savedTitle]
        let didExpire = expired.waitForExistence(timeout: 25)
        if !didExpire { print("Expiry hierarchy: \(app.debugDescription)") }
        XCTAssertTrue(didExpire)
        XCTAssertFalse(app.otherElements["weather.header"].exists)
        XCTAssertFalse(quickRain.exists)
        if fresh {
            let diagnostic = app.staticTexts["qa.recovery.diagnostics"].label
            XCTAssertTrue(diagnostic.contains("requests=0 "), diagnostic)
        }
        let retry = app.buttons["weather.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        for _ in 0..<10 where !retry.isHittable { app.swipeUp() }
        XCTAssertTrue(retry.isHittable)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "weather-expired-\(language)-\(maximum ? "maximum" : "standard")"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        retry.tap()
        let header = app.otherElements["weather.header"]
        let didRecover = header.waitForExistence(timeout: 20)
        if !didRecover {
            print("Recovery diagnostics: \(app.staticTexts["qa.recovery.diagnostics"].label)")
            print("Recovery hierarchy: \(app.debugDescription)")
        }
        XCTAssertTrue(didRecover)
        XCTAssertTrue(header.label.contains("20"), header.label)
        XCTAssertTrue(quickRain.waitForExistence(timeout: 10))
        XCTAssertFalse(expired.exists)
        if savedAt {
            let after = XCTAttachment(screenshot: app.screenshot())
            after.name = "weather-background-after-recovery"
            after.lifetime = .keepAlways
            add(after)
        }
    }

    private func checkNoCache(language: String, maximum: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAIntegratedRecovery", "-SoradamaQAOfflineRecovery",
                               "-SoradamaQANoCachedWeather", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch(); defer { app.terminate() }
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", language == "ja" ? "インターネットに接続されていません" : "offline")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Synthetic City"].exists)
        XCTAssertFalse(app.staticTexts["weather.dataTimeStamp"].exists)
        XCTAssertFalse(app.staticTexts["weather.savedDataNotice"].exists)
        let retry = app.buttons["weather.retry"]
        for _ in 0..<12 {
            if retry.exists && retry.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(retry.exists && retry.isHittable)
        retry.tap()
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 20))
        XCTAssertTrue(header.label.contains("20"), header.label)
        XCTAssertFalse(message.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "weather-no-cache-recovered-\(language)-\(maximum)"
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func check(language: String, maximum: Bool, offline: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-SoradamaQAWeatherFailure", "-SoradamaQAIntegratedRecovery",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US"]
        if maximum { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        if offline { app.launchArguments.append("-SoradamaQAOfflineRecovery") }
        app.launch(); defer { app.terminate() }
        let header = app.otherElements["weather.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 20))
        let notice = app.staticTexts["weather.savedDataNotice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 20))
        XCTAssertTrue(notice.label.contains(language == "ja" ? "保存済み" : "saved weather"), notice.label)
        XCTAssertTrue(notice.label.contains(language == "ja" ? "天気の対象日時" : "Weather data time"), notice.label)
        let stamp = app.descendants(matching: .any).matching(identifier: "weather.dataTimeStamp").firstMatch
        XCTAssertTrue(stamp.exists, "The saved forecast time belongs next to the place, above the temperature.")
        XCTAssertLessThanOrEqual(stamp.frame.maxY, header.frame.minY + 1)
        XCTAssertTrue(header.label.contains("Synthetic City"), header.label)
        XCTAssertTrue(stamp.isHittable)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "saved-place-and-time-\(language)-\(maximum)"
        shot.lifetime = .keepAlways
        add(shot)
        let cachedTime = stamp.label
        XCTAssertTrue(notice.label.contains(cachedTime), notice.label)
        if offline {
            XCTAssertTrue(notice.label.localizedCaseInsensitiveContains(language == "ja" ? "インターネットに接続されていません" : "offline"), notice.label)
        }
        let savedPrefix = language == "ja" ? "保存済みの天気" : "Saved weather"
        XCTAssertTrue(header.label.hasPrefix(savedPrefix), header.label)
        XCTAssertFalse(header.label.contains(language == "ja" ? "現在12" : "now 12"), header.label)
        XCTAssertTrue(header.label.contains("12"), header.label)
        let retry = app.buttons["weather.savedDataNotice"]
        for _ in 0..<15 {
            if retry.exists && retry.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(retry.exists && retry.isHittable)
        retry.tap()
        XCTAssertTrue(notice.waitForNonExistence(timeout: 15))
        XCTAssertTrue(header.label.contains("20"), header.label)
        XCTAssertTrue(stamp.exists)
        XCTAssertNotEqual(stamp.label, cachedTime)
        XCTAssertFalse(header.label.hasPrefix(savedPrefix), header.label)
        for _ in 0..<15 {
            if header.isHittable && header.frame.minY >= app.frame.minY + 30 { break }
            app.swipeDown()
        }
        XCTAssertTrue(header.isHittable)
        XCTAssertGreaterThanOrEqual(header.frame.minY, app.frame.minY + 30)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "weather-recovered-\(language)-\(maximum)"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
