import XCTest

/// 画面の自動アクセシビリティ検査。天気の取得にはネットワークを使う。
/// contrast / dynamicType / textClipped は磨りガラスや折り返しの誤検出があるため記録し、
/// QA/a11y-contrast.md と日英・最大文字の画面写真で別に確認する。
/// ナビゲーションバーの36ptのタップ領域はOS標準のため対象外。それ以外は失敗にする。
@MainActor
final class AccessibilityAuditTests: XCTestCase {
    override func setUpWithError() throws {
        // 監査の指摘は全部集める。画面の前提不成立はthrowでそのテストを終了する。
        continueAfterFailure = true
    }

    func testMainScreensPassAccessibilityAudit() throws {
        let app = launch(language: "ja", largestText: false)
        defer { app.terminate() }

        // 既存の設定を使う。初回案内の再検査のためにアプリを削除しない。
        let next = app.buttons["onboarding.next"]
        if next.waitForExistence(timeout: 10) {
            try audit(app, screen: "onboarding-1")
            try tap(next, in: app, stage: "onboarding-1-next")
            // 「次へ」は1・2ページ共通のため、ボタンの存在だけでは遷移を確認できない。
            let secondTitle = app.staticTexts.matching(identifier: "onboarding.title")
                .matching(NSPredicate(format: "label == %@", "集めて、ホーム画面にも飾れる")).firstMatch
            try waitUntilHittable(secondTitle, in: app, stage: "onboarding-2-ready")
            try audit(app, screen: "onboarding-2")
            try tap(next, in: app, stage: "onboarding-2-next")
            let city = app.buttons["onboarding.city"]
            try waitUntilHittable(city, in: app, stage: "onboarding-3-ready")
            try audit(app, screen: "onboarding-3")
            try tap(city, in: app, stage: "onboarding-city")
            let field = app.searchFields.firstMatch
            try requireExists(field, in: app, stage: "onboarding-search-field", timeout: 5)
            try waitUntilHittable(element("citySearch.close", in: app), in: app, stage: "onboarding-search-ready")
            sleep(1)
            try audit(app, screen: "city-search")
            try focusAndType("上越", into: field, in: app)
            let result = app.buttons["citySearch.result.6825489"]
            try requireExists(result, in: app, stage: "onboarding-search-result", timeout: 10)
            try audit(app, screen: "city-search-results")
            try tap(result, in: app, stage: "onboarding-select-city")
        }
        try requireExists(app.buttons["設定"], in: app, stage: "weather-toolbar", timeout: 20)
        let card = element("weather.todayOrb", in: app)
        try requireExists(card, in: app, stage: "today-orb-recorded", timeout: 30)
        // 節気などの当日は、初回の空玉記録後に演出が前面へ出る。
        // 実際の「空玉を見る」で閉じ、背後の画面を無理に操作しない。
        let celebration = app.buttons["空玉を見る"]
        if celebration.waitForExistence(timeout: 3) {
            try tap(celebration, in: app, stage: "dismiss-celebration")
            try requireGone(celebration, in: app, stage: "celebration-dismissed")
            let collectionClose = app.buttons["orb.collection.close"]
            try requireExists(collectionClose, in: app, stage: "celebration-collection", timeout: 10)
            try tap(collectionClose, in: app, stage: "close-celebration-collection")
            try requireGone(collectionClose, in: app, stage: "celebration-collection-closed")
        }
        try waitUntilHittable(card, in: app, stage: "weather-ready")
        sleep(1)
        try audit(app, screen: "weather-top")

        try openTodayOrb(in: app)
        try requireShareReady(in: app)
        try audit(app, screen: "today-orb-detail")
        try tap(app.buttons["orb.detail.close"], in: app, stage: "close-detail")
        try requireGone(element("orb.detail.date", in: app), in: app, stage: "detail-dismissed")
        sleep(1)
        try audit(app, screen: "collection")
        try tap(app.buttons["orb.collection.close"], in: app, stage: "close-collection")
        try requireGone(element("orb.collection.close", in: app), in: app, stage: "collection-dismissed")

        element("weather.content", in: app).swipeUp()
        sleep(1)
        try verifyVisibleDailyRowFrames(in: app)
        try audit(app, screen: "weather-scrolled")
        try openCitySearch(in: app, language: "ja")
        sleep(1)
        try audit(app, screen: "city-search-from-main")
        try closeCitySearch(in: app)
        try tap(app.buttons["設定"], in: app, stage: "open-settings")
        sleep(1)
        try audit(app, screen: "settings")
    }

    /// 15秒の一括監査が完了しない環境で、種類ごとの挙動を調査する専用テスト。
    /// 指摘を収集するだけで、監査合格の代わりにはしない。
    func testWeatherScrolledAuditDiagnostics() throws {
        guard ProcessInfo.processInfo.environment["SORADAMA_A11Y_DIAG"] == "1" else {
            throw XCTSkip("専用Simulatorの調査時だけ実行")
        }
        let app = launch(language: "ja", largestText: false)
        defer { app.terminate() }
        let content = element("weather.content", in: app)
        try requireExists(content, in: app, stage: "diagnostic-weather", timeout: 30)
        let firstDaily = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "weather.daily.row.")).firstMatch
        try requireExists(firstDaily, in: app, stage: "diagnostic-daily-row", timeout: 20)
        try reveal(firstDaily, scrolling: content, in: app, stage: "diagnostic-daily-visible")
        try verifyVisibleDailyRowFrames(in: app)
        screenshot(app, "diagnostic-weather-scrolled")
        let types: [(String, XCUIAccessibilityAuditType)] = [
            ("hitRegion", .hitRegion), ("elementDetection", .elementDetection),
            ("sufficientDescription", .sufficientElementDescription), ("trait", .trait),
            ("contrast", .contrast), ("dynamicType", .dynamicType), ("textClipped", .textClipped)
        ]
        for (name, type) in types {
            var descriptions: [String] = []
            var captured: [XCUIAccessibilityAuditIssue] = []
            do {
                try app.performAccessibilityAudit(for: type) { issue in
                    descriptions.append(issue.detailedDescription)
                    if name == "contrast" || name == "dynamicType" { captured.append(issue) }
                    return true
                }
                print("QA_AUDIT \(name) completed issues=\(descriptions.count)")
                for issue in captured.prefix(12) {
                    if let element = issue.element {
                        let detail = "type=\(name) id=\(element.identifier) label=\(element.label) frame=\(element.frame)"
                        print("QA_ELEMENT \(detail)")
                        descriptions.append(detail)
                    }
                }
            } catch {
                print("QA_AUDIT \(name) failed \((error as NSError).domain) code=\((error as NSError).code)")
            }
            let note = XCTAttachment(string: descriptions.joined(separator: "\n"))
            note.name = "diagnostic-\(name)"
            note.lifetime = .keepAlways
            add(note)
        }
    }

    func testLargestAccessibilityTextScreens() throws {
        try verifyNavigation(language: "ja", largestText: true)
    }

    func testEnglishLargestAccessibilityTextScreens() throws {
        try verifyNavigation(language: "en", largestText: true)
    }

    func testEnglishStandardTextScreens() throws {
        try verifyNavigation(language: "en", largestText: false)
    }

    func testWeatherScrolledJapaneseMaximum() throws { try inspectScrolledMaximum(language: "ja") }
    func testWeatherScrolledEnglishMaximum() throws { try inspectScrolledMaximum(language: "en") }
    func testHourlyJapaneseStandard() throws { try inspectHourly(language: "ja", maximum: false) }
    func testHourlyJapaneseMaximum() throws { try inspectHourly(language: "ja", maximum: true) }
    func testHourlyEnglishStandard() throws { try inspectHourly(language: "en", maximum: false) }
    func testHourlyEnglishMaximum() throws { try inspectHourly(language: "en", maximum: true) }
    func testRainVoiceEnglishStandard() throws { try inspectRainVoice(maximum: false) }
    func testRainVoiceEnglishMaximum() throws { try inspectRainVoice(maximum: true) }
    func testAttributionJapaneseStandard() throws { try inspectRadarAttribution(language: "ja", maximum: false) }
    func testAttributionJapaneseMaximum() throws { try inspectRadarAttribution(language: "ja", maximum: true) }
    func testAttributionEnglishStandard() throws { try inspectRadarAttribution(language: "en", maximum: false) }
    func testAttributionEnglishMaximum() throws { try inspectRadarAttribution(language: "en", maximum: true) }

    private func inspectRadarAttribution(language: String, maximum: Bool) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_ATTRIBUTION_QA"] == "1", "専用Simulatorのみ")
        let app = launch(language: language, largestText: maximum)
        defer { app.terminate() }
        let en = language == "en"
        let settings = app.buttons[en ? "Settings" : "設定"].firstMatch
        try requireExists(settings, in: app, stage: "attribution-settings", timeout: 30)
        try tap(settings, in: app, stage: "open-settings")
        let details = app.buttons["settings.attribution"].firstMatch
        for _ in 0..<12 {
            if details.exists && details.isHittable && app.frame.insetBy(dx: 0, dy: 90).contains(details.frame) { break }
            app.swipeUp()
        }
        try tap(details, in: app, stage: "open-attribution")
        try requireExists(app.navigationBars[en ? "Data Sources and Terms" : "データの出典と利用条件"], in: app, stage: "attribution-open", timeout: 10)
        let processing = element("attribution.radar.processing", in: app)
        for _ in 0..<12 { if processing.exists && app.frame.insetBy(dx: 0, dy: 70).contains(processing.frame) { break }; app.swipeUp() }
        try requireExists(processing, in: app, stage: "radar-processing", timeout: 10)
        XCTAssertTrue(app.frame.insetBy(dx: 0, dy: 70).contains(processing.frame))
        XCTAssertEqual(processing.label, en ? "For display, Soradama splits and processes some of the images." : "表示のため、空玉が一部の画像を分割・加工しています。")
        screenshot(app, "attribution-\(language)-\(maximum ? "max" : "standard")")
    }

    private func inspectRainVoice(maximum: Bool) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_RAIN_VOICE_QA"] == "1", "専用Simulatorのみ")
        let app = launch(language: "en", largestText: maximum)
        defer { app.terminate() }
        let header = element("weather.header", in: app)
        try requireExists(header, in: app, stage: "rain-voice-header", timeout: 30)
        sleep(2)
        screenshot(app, maximum ? "rain-voice-en-max" : "rain-voice-en-standard")
        let label = header.label
        let note = XCTAttachment(string: label); note.name = "rain-voice-label"; note.lifetime = .keepAlways; add(note)
        XCTAssertTrue(label.contains("Keep an eye on the sky"), "Current forecast may select a different line: \(label)")
    }

    private func inspectHourly(language: String, maximum: Bool) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_HOURLY_SIZE_QA"] == "1", "専用Simulatorのみ")
        let app = launch(language: language, largestText: maximum)
        defer { app.terminate() }
        let content = element("weather.content", in: app)
        try requireExists(content, in: app, stage: "hourly-weather", timeout: 30)
        let hourly = element("weather.hourly.scroll", in: app)
        try reveal(hourly, scrolling: content, in: app, stage: "hourly-visible")
        screenshot(app, "\(language)-\(maximum ? "max" : "standard")-hourly")
        let items = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "weather.hourly.hour."))
        let visible = items.allElementsBoundByIndex.filter { $0.frame.intersects(app.frame.insetBy(dx: 0, dy: 90)) && $0.frame.width > 0 }
        guard !visible.isEmpty else { throw failure(app, stage: "hourly-rows", message: "時間別予報を確認できない") }
        let info = visible.prefix(4).map { "label=\($0.label) frame=\($0.frame)" }.joined(separator: "\n")
        let note = XCTAttachment(string: info); note.name = "\(language)-\(maximum ? "max" : "standard")-hourly-elements"; note.lifetime = .keepAlways; add(note)
    }

    private func inspectScrolledMaximum(language: String) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SORADAMA_A11Y_SCROLLED_MAX"] == "1", "専用Simulatorのみ")
        let app = launch(language: language, largestText: true)
        defer { app.terminate() }
        let content = element("weather.content", in: app)
        try requireExists(content, in: app, stage: "max-weather", timeout: 30)
        let search = app.buttons[language == "ja" ? "都市を検索" : "Search cities"].firstMatch
        try requireExists(search, in: app, stage: "max-toolbar", timeout: 10)
        XCTAssertGreaterThanOrEqual(content.frame.minY, search.frame.maxY,
                                    "最大文字ではスクロール内容を上部ボタンの下に表示する")
        let daily = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "weather.daily.row.")).firstMatch
        try requireExists(daily, in: app, stage: "max-daily-row", timeout: 30)
        try reveal(daily, scrolling: content, in: app, stage: "max-daily-visible")
        for _ in 0..<4 {
            if app.frame.insetBy(dx: 0, dy: 90).contains(daily.frame) { break }
            let start = content.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = content.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        screenshot(app, "\(language)-max-weather-scrolled")
        try verifyVisibleDailyRowFrames(in: app)
        let audits: [(String, XCUIAccessibilityAuditType)] = [("dynamicType", .dynamicType), ("textClipped", .textClipped)]
        for (name, type) in audits {
            var descriptions: [String] = []
            var issueCount = 0
            do {
                try app.performAccessibilityAudit(for: type) { issue in
                    issueCount += 1
                    descriptions.append(issue.detailedDescription)
                    if let element = issue.element {
                        descriptions.append("id=\(element.identifier) label=\(element.label) frame=\(element.frame)")
                    }
                    return true
                }
                print("QA_MAX_AUDIT \(language) \(name) issues=\(issueCount)")
            } catch {
                print("QA_MAX_AUDIT \(language) \(name) error=\((error as NSError).domain) code=\((error as NSError).code)")
            }
            let note = XCTAttachment(string: descriptions.joined(separator: "\n"))
            note.name = "\(language)-max-\(name)"; note.lifetime = .keepAlways; add(note)
        }
    }

    private func launch(language: String, largestText: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ja" ? "ja_JP" : "en_US",
            "-SoradamaQASeasonalDate", "2026-09-20",
        ]
        if largestText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
    }

    private func verifyNavigation(language: String, largestText: Bool) throws {
        let app = launch(language: language, largestText: largestText)
        defer { app.terminate() }
        let prefix = "\(language)-\(largestText ? "ax-xxxl" : "standard")"
        try openCitySearch(in: app, language: language)
        screenshot(app, "\(prefix)-city-search")
        try closeCitySearch(in: app)
        try requireExists(element("weather.content", in: app), in: app, stage: "weather-content", timeout: 20)
        try requireExists(element("weather.todayOrb", in: app), in: app, stage: "today-orb-recorded", timeout: 20)
        screenshot(app, "\(prefix)-weather")
        try openTodayOrb(in: app)
        screenshot(app, "\(prefix)-today-orb-detail")
        try requireShareReady(in: app)
        screenshot(app, "\(prefix)-today-orb-detail-share-ready")
        try tap(app.buttons["orb.detail.close"], in: app, stage: "close-detail")
        try requireGone(element("orb.detail.date", in: app), in: app, stage: "detail-dismissed")
        try tap(app.buttons["orb.collection.close"], in: app, stage: "close-collection")
        try requireGone(element("orb.collection.close", in: app), in: app, stage: "collection-dismissed")
    }

    private func openCitySearch(in app: XCUIApplication, language: String) throws {
        let search = app.buttons[language == "ja" ? "都市を検索" : "Search cities"].firstMatch
        try requireExists(search, in: app, stage: "weather-search-button", timeout: 20)
        try tap(search, in: app, stage: "open-city-search")
        try requireExists(app.searchFields.firstMatch, in: app, stage: "city-search-field", timeout: 5)
        try waitUntilHittable(element("citySearch.close", in: app), in: app, stage: "city-search-open")
    }

    private func closeCitySearch(in app: XCUIApplication) throws {
        try tap(element("citySearch.close", in: app), in: app, stage: "close-city-search")
        try requireGone(element("citySearch.close", in: app), in: app, stage: "city-search-dismissed")
    }

    private func openTodayOrb(in app: XCUIApplication) throws {
        let card = element("weather.todayOrb", in: app)
        try reveal(card, scrolling: element("weather.content", in: app), in: app, stage: "today-orb-visible")
        try tap(card, in: app, stage: "open-today-orb", within: app.frame.insetBy(dx: 0, dy: 90))
        // 詳細への遷移を、画像生成後にだけ現れる共有ボタンとは別に確認する。
        try requireExists(element("orb.collection.close", in: app), in: app, stage: "collection-open", timeout: 15)
        try requireExists(element("orb.detail.date", in: app), in: app, stage: "detail-open", timeout: 5)
    }

    private func requireShareReady(in app: XCUIApplication) throws {
        let share = element("orb.detail.share", in: app)
        try requireExists(share, in: app, stage: "share-image-generated", timeout: 15)
        try reveal(share, scrolling: element("orb.detail.scroll", in: app), in: app, stage: "share-visible")
        try waitUntilHittable(share, in: app, stage: "share-ready")
        // 生成と操作可能性だけを検証する。共有先への送信は行わない。
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func verifyVisibleDailyRowFrames(in app: XCUIApplication) throws {
        let viewport = app.frame.insetBy(dx: 0, dy: 90)
        let rows = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "weather.daily.row."))
            .allElementsBoundByIndex
        let visibleFrames = rows.map(\.frame).filter { viewport.contains($0) && $0.width > 0 && $0.height > 0 }
        let note = XCTAttachment(string: visibleFrames.map(String.init(describing:)).joined(separator: "\n"))
        note.name = "daily-forecast-visible-row-frames"
        note.lifetime = .keepAlways
        add(note)
        // XCUI の座標は浮動小数点のため、44pt が 43.999999… と返ることがある。
        guard !visibleFrames.isEmpty, visibleFrames.allSatisfy({ $0.height >= 44 - 0.001 }) else {
            throw failure(app, stage: "daily-row-frames", message: "画面内の日別予報を44pt以上の読み上げ領域で確認できない")
        }
    }

    private func requireForeground(_ app: XCUIApplication, stage: String) throws {
        guard app.state == .runningForeground else {
            throw failure(app, stage: stage, message: "アプリが前面にいない: \(app.state.rawValue)")
        }
    }

    private func requireExists(_ element: XCUIElement, in app: XCUIApplication, stage: String, timeout: TimeInterval) throws {
        guard element.waitForExistence(timeout: timeout) else {
            throw failure(app, stage: stage, message: "必要な要素が存在しない")
        }
        try requireForeground(app, stage: stage)
    }

    private func requireGone(_ element: XCUIElement, in app: XCUIApplication, stage: String) throws {
        guard element.waitForNonExistence(timeout: 12) else {
            throw failure(app, stage: stage, message: "閉じた画面の要素が残っている")
        }
    }

    private func waitUntilHittable(_ element: XCUIElement, in app: XCUIApplication, stage: String) throws {
        try requireForeground(app, stage: stage)
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard element.exists else { return false }
            let visible = element.frame.intersection(app.frame)
            guard !visible.isNull, visible.width > 0, visible.height > 0 else { return false }
            return element.isHittable
        }, object: nil)
        guard XCTWaiter.wait(for: [expectation], timeout: 10) == .completed else {
            throw failure(app, stage: stage, message: "画面内で操作可能にならない")
        }
    }

    private func tap(_ element: XCUIElement, in app: XCUIApplication, stage: String, within viewport: CGRect? = nil) throws {
        try waitUntilHittable(element, in: app, stage: stage)
        let frame = element.frame
        let visible = viewport.map { frame.intersection($0) }
        let note = XCTAttachment(string: "stage=\(stage) type=\(element.elementType.rawValue) frame=\(frame) visible=\(String(describing: visible))")
        note.name = "navigation-\(stage)"
        note.lifetime = .keepAlways
        add(note)
        if let visible {
            guard !visible.isNull, visible.width >= 44, visible.height >= 44 else {
                throw failure(app, stage: stage, message: "安全に押せる可視領域がない")
            }
            let origin = app.frame.origin
            let y = stage == "open-today-orb" ? visible.maxY - min(32, visible.height * 0.25) : visible.midY
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: visible.midX - origin.x, dy: y - origin.y)).tap()
        } else {
            element.tap()
        }
    }

    private func reveal(_ element: XCUIElement, scrolling scroll: XCUIElement, in app: XCUIApplication, stage: String) throws {
        try requireExists(element, in: app, stage: stage, timeout: 5)
        // 部分的に見えるカードをisHittableだけで判定せず、固定ツールバーと画面端から離す。
        let viewport = app.frame.insetBy(dx: 0, dy: 90)
        for _ in 0..<8 {
            try requireForeground(app, stage: stage)
            let frame = element.frame
            if viewport.contains(frame) { return }
            // 初回の説明を展開したカードは画面より高いことがある。
            // 全体の包含を要求せず、安全な可視部分を確保してその中心を押す。
            let visible = viewport.intersection(frame)
            // 大きなカード全体が収まらなくても、十分な面積を安全に押せるなら進む。
            if !visible.isNull, visible.width >= 44,
               visible.height >= min(100, frame.height * 0.6) { return }
            if frame.height > viewport.height,
               visible.width >= min(frame.width, viewport.width) * 0.8,
               visible.height >= viewport.height * 0.8 { return }
            guard scroll.exists else { break }
            let upward = frame.midY > viewport.midY
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: upward ? 0.70 : 0.35))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: upward ? 0.35 : 0.70))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        throw failure(app, stage: stage, message: "要素を画面内へスクロールできない")
    }

    private struct NavigationFailure: Error, CustomStringConvertible {
        let description: String
    }

    private func failure(_ app: XCUIApplication, stage: String, message: String) -> NavigationFailure {
        screenshot(app, "failure-\(stage)")
        let note = XCTAttachment(string: "stage=\(stage)\n\(message)\n\(app.debugDescription)")
        note.name = "failure-\(stage)-hierarchy"
        note.lifetime = .keepAlways
        add(note)
        return NavigationFailure(description: "\(stage): \(message)")
    }

    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func audit(_ app: XCUIApplication, screen: String) throws {
        try requireForeground(app, stage: "audit-\(screen)")
        let started = ProcessInfo.processInfo.systemUptime
        var trace: [String] = []
        var skipped: [String] = []
        func mark(_ event: String) {
            let line = String(format: "%.3f", ProcessInfo.processInfo.systemUptime - started) + " " + event
            trace.append(line)
            print("[SoradamaAudit] \(screen) \(line)")
        }
        defer {
            let note = XCTAttachment(string: trace.joined(separator: "\n"))
            note.name = "a11y-\(screen)-trace"
            note.lifetime = .keepAlways
            add(note)
            if !skipped.isEmpty {
                let skippedNote = XCTAttachment(string: skipped.joined(separator: "\n"))
                skippedNote.name = "a11y-\(screen)-skipped-contrast-dynamictype"
                skippedNote.lifetime = .keepAlways
                add(skippedNote)
            }
        }
        mark("screenshot.begin")
        screenshot(app, "a11y-\(screen)")
        mark("screenshot.end")
        var issueNumber = 0
        do {
            try XCTContext.runActivity(named: "アクセシビリティ検査: \(screen)") { _ in
                mark("audit.begin")
                try app.performAccessibilityAudit(for: .all) { issue in
                    issueNumber += 1
                    let number = issueNumber
                    mark("issue.\(number).begin type=\(issue.auditType.rawValue)")
                    defer { mark("issue.\(number).end") }
                    switch issue.auditType {
                    case .contrast, .dynamicType, .textClipped:
                        skipped.append(issue.compactDescription)
                        return true
                    case .hitRegion where Self.isInNavigationBar(issue.element, of: app, mark: mark):
                        skipped.append(issue.compactDescription)
                        return true
                    default:
                        return false
                    }
                }
                mark("audit.end")
            }
        } catch {
            let error = error as NSError
            mark("audit.error domain=\(error.domain) code=\(error.code) \(error.localizedDescription)")
            throw error
        }
    }

    private static func isInNavigationBar(_ element: XCUIElement?, of app: XCUIApplication, mark: (String) -> Void) -> Bool {
        guard let element else { return false }
        mark("navbar.element.exists.begin")
        let exists = element.exists
        mark("navbar.element.exists.end")
        guard exists else { return false }
        mark("navbar.element.frame.begin")
        let frame = element.frame
        mark("navbar.element.frame.end")
        mark("navbar.list.begin")
        let bars = app.navigationBars.allElementsBoundByIndex
        mark("navbar.list.end")
        return bars.contains {
            mark("navbar.frame.begin")
            let barFrame = $0.frame
            mark("navbar.frame.end")
            return barFrame.contains(frame)
        }
    }

    private func focusAndType(_ text: String, into field: XCUIElement, in app: XCUIApplication) throws {
        for _ in 0..<3 {
            try tap(field, in: app, stage: "focus-search")
            let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: field)
            if XCTWaiter.wait(for: [focused], timeout: 3) == .completed {
                field.typeText(text)
                return
            }
        }
        throw failure(app, stage: "focus-search", message: "検索欄に入力フォーカスが移らない")
    }
}
