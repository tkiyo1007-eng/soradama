import Testing
import Foundation
@testable import AuroraWeather

struct GrowthEngagementTests {
    @Test("時間別を3秒以上読んで先頭へ戻ったときだけ、一度だけ完了する")
    func hourlyReadingNeedsVisibleTimeAndReturnToTop() {
        let start = ContinuousClock.Instant.now
        var reading = ForecastReading()
        func moved(_ position: ForecastReading.Position, _ seconds: Int) -> Bool {
            reading.finished(at: position, now: start + .seconds(seconds))
        }
        #expect(!moved(.top, 0))
        #expect(!moved(.hourly, 0))
        #expect(!moved(.other, 2))
        #expect(!moved(.top, 8))
        #expect(!moved(.hourly, 9))
        #expect(!moved(.other, 12))
        #expect(moved(.top, 13))
        #expect(!moved(.top, 14))
    }

    @Test("予報の閲覧は端末の別々の3日で成立し、同日の再起動や時計の逆行では増えない")
    func distinctForecastDays() throws {
        let defaults = Self.makeDefaults()
        func visit(_ key: String) throws -> ReviewPromptPolicy {
            let date = try #require(Self.orb(dateKey: key).date)
            let policy = ReviewPromptPolicy(defaults: defaults, currentVersion: "1", now: { date })
            policy.recordForecastView()
            return policy
        }
        for key in ["2026-10-10", "2026-10-10", "2026-10-09", "2026-10-15"] {
            let policy = try visit(key)
            #expect(!policy.reserveAfterForecast(todayOrb: nil))
        }
        let policy = try visit("2026-10-20")
        let reversed = try visit("2026-10-19")
        #expect(!reversed.reserveAfterForecast(todayOrb: nil))
        #expect(!policy.reserveAfterForecast(todayOrb: Self.orb(isMilestone: true)))
        #expect(!policy.reserveAfterForecast(todayOrb: Self.orb(dateKey: "2026-02-04")))
        #expect(!policy.reserveAfterForecast(todayOrb: Self.orb(dateKey: "2026-09-26", timeOfDay: .night)))
        #expect(policy.reserveAfterForecast(todayOrb: nil))
        #expect(!policy.reserveAfterForecast(todayOrb: nil))
        #expect(!policy.reserveIfEligible(todayOrb: Self.orb(), streak: 3))
    }

    @Test("予報でも当日の閲覧が必要で、コレクションでの依頼から120日は待つ")
    func forecastRespectsCollectionCooldown() throws {
        let defaults = Self.makeDefaults()
        let start = try #require(Self.orb().date)
        let first = ReviewPromptPolicy(defaults: defaults, currentVersion: "1", now: { start })
        #expect(first.reserveIfEligible(todayOrb: Self.orb(), streak: 2))
        for day in [0, 1, 119, 120] {
            let date = start.addingTimeInterval(Double(day) * 86_400)
            let policy = ReviewPromptPolicy(defaults: defaults, currentVersion: "2", now: { date })
            let orb = Self.orb(dateKey: DailyOrb.key(for: date))
            #expect(!policy.reserveAfterForecast(todayOrb: orb))
            policy.recordForecastView()
            #expect(policy.reserveAfterForecast(todayOrb: orb) == (day == 120))
        }
    }

    @Test("予報からの依頼後はコレクションでも120日と版更新の両方を待ち、節目の日は次に譲る")
    func collectionAfterForecastSharesCooldownAndVersion() throws {
        let defaults = Self.makeDefaults()
        let start = try #require(Self.orb().date).addingTimeInterval(12 * 3600)
        func policy(_ version: String, at date: Date) -> ReviewPromptPolicy {
            ReviewPromptPolicy(defaults: defaults, currentVersion: version, now: { date })
        }
        for day in [-2, -1, 0] {
            policy("1.8.25", at: start.addingTimeInterval(Double(day) * 86_400)).recordForecastView()
        }
        try #require(policy("1.8.25", at: start).reserveAfterForecast(todayOrb: Self.orb()))
        let eligibleAt = start.addingTimeInterval(120 * 86_400)
        let key = DailyOrb.key(for: eligibleAt)
        let orb = Self.orb(dateKey: key)
        let before = policy("1.8.26", at: eligibleAt.addingTimeInterval(-1))
        #expect(!before.reserveIfEligible(todayOrb: orb, streak: 3))
        #expect(!policy("1.8.25", at: eligibleAt).reserveIfEligible(todayOrb: orb, streak: 3))
        let next = policy("1.8.26", at: eligibleAt)
        #expect(!next.reserveIfEligible(todayOrb: Self.orb(dateKey: key, isMilestone: true), streak: 7))
        #expect(next.reserveIfEligible(todayOrb: orb, streak: 3))
        next.recordForecastView()
        #expect(!next.reserveAfterForecast(todayOrb: orb))
    }

    @Test("今日の空玉がない日と2日未満では評価依頼を予約しない")
    func reviewPromptRequiresTodayOrbAndStreak() {
        let defaults = Self.makeDefaults()
        let policy = ReviewPromptPolicy(defaults: defaults, currentVersion: "1.8.5")

        #expect(!policy.reserveIfEligible(todayOrb: nil, streak: 5))
        #expect(!policy.reserveIfEligible(todayOrb: Self.orb(), streak: 1))
    }

    @Test("2日目以降は、その日何回目の起動でも一度だけ予約する")
    func reviewPromptIsReservedOncePerVersion() {
        let defaults = Self.makeDefaults()
        let policy = ReviewPromptPolicy(defaults: defaults, currentVersion: "1.8.5")

        #expect(policy.reserveIfEligible(todayOrb: Self.orb(), streak: 2))
        #expect(!policy.reserveIfEligible(todayOrb: Self.orb(), streak: 2))
    }

    @Test("お祝いの演出が出る日は評価依頼をしない")
    func reviewPromptAvoidsCelebrationDays() throws {
        let defaults = Self.makeDefaults()
        let policy = ReviewPromptPolicy(defaults: defaults, currentVersion: "1.8.5")

        #expect(!policy.reserveIfEligible(todayOrb: Self.orb(isMilestone: true), streak: 7))

        let solarTermDay = Self.orb(dateKey: "2026-02-04")
        try #require(solarTermDay.solarTerm != nil)
        #expect(!policy.reserveIfEligible(todayOrb: solarTermDay, streak: 4))

        let fullMoonNight = Self.orb(dateKey: "2026-09-26", timeOfDay: .night)
        try #require(fullMoonNight.moonPhase == .fullMoon)
        #expect(!policy.reserveIfEligible(todayOrb: fullMoonNight, streak: 4))
    }

    @Test("バージョンが変わっても120日間は再依頼しない")
    func reviewPromptHonorsCooldownAcrossVersions() {
        let defaults = Self.makeDefaults()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let first = ReviewPromptPolicy(
            defaults: defaults,
            currentVersion: "1.8.5",
            now: { start }
        )
        #expect(first.reserveIfEligible(todayOrb: Self.orb(), streak: 3))

        let tooSoon = ReviewPromptPolicy(
            defaults: defaults,
            currentVersion: "1.9.0",
            now: { start.addingTimeInterval(119 * 24 * 60 * 60) }
        )
        #expect(!tooSoon.reserveIfEligible(todayOrb: Self.orb(), streak: 4))

        let afterCooldown = ReviewPromptPolicy(
            defaults: defaults,
            currentVersion: "1.9.0",
            now: { start.addingTimeInterval(120 * 24 * 60 * 60) }
        )
        #expect(afterCooldown.reserveIfEligible(todayOrb: Self.orb(), streak: 4))
    }

    @Test("端末時計が巻き戻った場合は評価依頼を抑止する")
    func reviewPromptRejectsClockRollback() {
        let defaults = Self.makeDefaults()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let first = ReviewPromptPolicy(
            defaults: defaults,
            currentVersion: "1.8.5",
            now: { start }
        )
        #expect(first.reserveIfEligible(todayOrb: Self.orb(), streak: 3))

        let rolledBack = ReviewPromptPolicy(
            defaults: defaults,
            currentVersion: "2.0.0",
            now: { start.addingTimeInterval(-60) }
        )
        #expect(!rolledBack.reserveIfEligible(todayOrb: Self.orb(), streak: 4))
    }

    @Test("App Storeとレビューのリンクが正しい")
    func appStoreLinksAreValid() {
        #expect(AppStoreLinks.app.scheme == "https")
        #expect(AppStoreLinks.app.absoluteString.contains("id6788443049"))
        #expect(AppStoreLinks.writeReview.scheme == "https")
        #expect(AppStoreLinks.writeReview.query?.contains("action=write-review") == true)
    }

    @Test("共有本文に空玉の説明とクリック可能なリンクを含める")
    func shareContentIncludesInvitationAndStoreLink() {
        #expect(!SoradamaShareContent.subject.isEmpty)
        #expect(!SoradamaShareContent.message.isEmpty)
        #expect(SoradamaShareContent.messageWithStoreLink.contains(SoradamaShareContent.message))
        #expect(SoradamaShareContent.messageWithStoreLink.contains(AppStoreLinks.app.absoluteString))
        #expect(SoradamaShareContent.messageWithStoreLink.contains(SoradamaShareContent.hashtag))
        #expect(SoradamaShareContent.imageFooter.contains(SoradamaShareContent.hashtag))
    }

    @Test("今日の空玉Widget用URLスキームがアプリに登録されている")
    func widgetDeepLinkSchemeIsRegistered() {
        let urlTypes = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        let schemes = urlTypes?.flatMap { urlType in
            urlType["CFBundleURLSchemes"] as? [String] ?? []
        } ?? []

        #expect(schemes.contains(SoradamaURL.scheme))
        #expect(SoradamaURL.opensCollection(SoradamaURL.collection))
        #expect(!SoradamaURL.opensCollection(URL(string: "soradama://settings")!))
        #expect(!SoradamaURL.opensCollection(URL(string: "soradama://collection/history")!))
        #expect(!SoradamaURL.opensCollection(URL(string: "soradama://collection?source=external")!))
    }

    @Test("今日の空玉カードは記録元の先頭ページだけに出す")
    func todayOrbCardOnlyAppearsOnPrimaryPage() {
        #expect(TodayOrbCardPolicy.shouldShow(
            pageID: "current",
            primaryPageID: "current",
            hasTodayOrb: true
        ))
        #expect(!TodayOrbCardPolicy.shouldShow(
            pageID: "saved-city",
            primaryPageID: "current",
            hasTodayOrb: true
        ))
        #expect(!TodayOrbCardPolicy.shouldShow(
            pageID: "current",
            primaryPageID: "current",
            hasTodayOrb: false
        ))
        #expect(!TodayOrbCardPolicy.shouldShow(
            pageID: "current",
            primaryPageID: nil,
            hasTodayOrb: true
        ))
    }

    @Test("最初の空という案内は全記録が1個のときに出す")
    func firstOrbMessageRequiresFirstCollectionEntry() {
        #expect(TodayOrbCardPolicy.progressMessage(totalOrbCount: 1, streak: 1)
                == String(localized: "最初の空を集めました"))
    }

    @Test("記録が途切れた後は最初の空という案内に戻らない", arguments: [2, 3, 30])
    func resumedCollectionDoesNotClaimFirstOrb(orbCount: Int) {
        #expect(TodayOrbCardPolicy.progressMessage(totalOrbCount: orbCount, streak: 1)
                == String(localized: "今日の空を集めました"))
    }

    @Test("2日以上続いているときは連続日数を伝える", arguments: [2, 3, 7])
    func consecutiveCollectionMessageKeepsStreak(streak: Int) {
        #expect(TodayOrbCardPolicy.progressMessage(totalOrbCount: 30, streak: streak)
                == String(localized: "\(streak)日連続で集めています"))
    }

    @Test("空玉がないときは未記録の案内を展開する")
    func emptyCollectionExpandsRecordingGuide() {
        let presentation = OrbRecordingGuidePresentation(orbCount: 0)
        #expect(presentation == .empty)
        #expect(presentation.initiallyExpanded)
        #expect(presentation.title == String(localized: "まだ空玉はありません"))
    }

    @Test("最初の数個にはカレンダーに並ぶ案内を折りたたんで出す", arguments: [1, 2, 3])
    func beginningCollectionKeepsGuideCompact(orbCount: Int) {
        let presentation = OrbRecordingGuidePresentation(orbCount: orbCount)
        #expect(presentation == .beginning)
        #expect(!presentation.initiallyExpanded)
    }

    @Test("4個目以降は普段の記録ガイドを維持する", arguments: [4, 30, 365])
    func establishedCollectionKeepsRegularGuide(orbCount: Int) {
        let presentation = OrbRecordingGuidePresentation(orbCount: orbCount)
        #expect(presentation == .established)
        #expect(!presentation.initiallyExpanded)
        #expect(presentation.title == String(localized: "空玉はいつ残る？"))
        #expect(presentation.summary
                == String(localized: "アプリで自分の空の当日の日別予報が揃ったとき、自動で記録されます。"))
    }

    private static func orb(
        dateKey: String = "2026-10-20",
        isMilestone: Bool = false,
        timeOfDay: TimeOfDay = .day
    ) -> DailyOrb {
        DailyOrb(
            dateKey: dateKey,
            kind: .clear,
            tempMax: 22,
            tempMin: 14,
            humidity: 55,
            precipProbability: 0,
            placeName: "",
            isMilestone: isMilestone,
            timeOfDay: timeOfDay
        )
    }

    private static func makeDefaults() -> UserDefaults {
        let suiteName = "GrowthEngagementTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}
