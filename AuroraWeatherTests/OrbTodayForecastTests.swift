import Foundation
import Testing
@testable import AuroraWeather

/// 各テスト固有の一時UserDefaultsのみ使用。singleton・実App Groupへは触れない。
@MainActor @Suite(.serialized) struct OrbTodayForecastTests {
    private static let storageKey = "soradama.dailyOrbs"

    @Test("同じ地点の日付が重複した予報は使わず、既存の空玉を保持する")
    func duplicateDayDoesNotReplaceStoredOrb() throws {
        let now = Date()
        let start = Calendar.current.startOfDay(for: now)
        let later = start.addingTimeInterval(3600)
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: start))
        let original = day(start, high: 24, low: 12, kind: .rain)
        let conflict = day(later, high: 7, low: 1, kind: .snow)
        let invalid = day(later, high: 1, low: 7)
        let next = day(tomorrow, high: 21, low: 11)
        try withStore { store, defaults in
            _ = store.recordToday(from: bundle(now, days: [original]), placeName: "Original QA", latitude: 35, now: now)
            let before = store.orbs
            let revision = store.revision
            let storedBytes = defaults.map { $0.data(forKey: Self.storageKey) }
            for duplicate in [[original, conflict, next], [conflict, original, next], [original, invalid, next]] {
                let weather = bundle(now, days: duplicate)
                #expect(weather.dayForecast(for: now) == nil)
                #expect(weather.upcomingDays(from: now).map(\.id) == [next.id])
                #expect(store.recordToday(from: weather, placeName: "Changed QA", latitude: -33, now: now)
                    == .waitingForDailyForecast(hasExistingOrb: true))
                #expect(store.orbs == before)
                #expect(store.revision == revision)
                #expect(defaults.map { $0.data(forKey: Self.storageKey) } == storedBytes)
            }
        }
        try withStore { store, defaults in
            let outcome = store.recordToday(from: bundle(now, days: [original, conflict]), placeName: "QA", latitude: 35, now: now)
            #expect(outcome == .waitingForDailyForecast(hasExistingOrb: false))
            #expect(store.orbs.isEmpty)
            #expect(defaults.allSatisfy { $0.data(forKey: Self.storageKey) == nil })
        }
    }

    @Test("今日の日別予報がなければ現在気温や翌日の天気で空玉を作らない")
    func missingTodayDoesNotUseTomorrow() throws {
        let now = Date()
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: now))
        try withStore { store, defaults in
            for days in [[], [day(tomorrow, high: -3, low: -10, kind: .snow)]] {
                let outcome = store.recordToday(from: bundle(now, days: days), placeName: "QA", latitude: 35, now: now)
                #expect(outcome == .waitingForDailyForecast(hasExistingOrb: false))
                #expect(outcome.recordedResult == nil)
                #expect(store.orbs.isEmpty)
                #expect(store.revision == 0)
                #expect(store.streak == 0)
                #expect(defaults.allSatisfy { $0.data(forKey: Self.storageKey) == nil })
            }
        }
    }

    @Test("欠測なら既存当日の全フィールド・revision・両保存先JSON・連続日数を完全保持")
    func missingTodayPreservesExistingRecordExactly() throws {
        let now = Date()
        try withStore { store, defaults in
            _ = store.recordToday(from: bundle(now, days: [day(now, high: 28, low: 12, kind: .thunderstorm)]), placeName: "Original QA", latitude: -33, now: now)
            let before = store.orbs
            let revision = store.revision
            let streak = store.streak
            let saved = defaults.map { $0.data(forKey: Self.storageKey) }
            for _ in 0..<3 {
                let outcome = store.recordToday(from: bundle(now, days: []), placeName: "Changed QA", latitude: 35, now: now)
                #expect(outcome == .waitingForDailyForecast(hasExistingOrb: true))
                #expect(store.orbs == before)
                #expect(store.revision == revision)
                #expect(store.streak == streak)
                #expect(defaults.map { $0.data(forKey: Self.storageKey) } == saved)
            }
            #expect(before[DailyOrb.key(for: now)]?.hemisphere == .southern)
            #expect(before[DailyOrb.key(for: now)]?.isMilestone == true)
        }
    }

    @Test("日別予報の順序が違っても地点の今日を空玉に使う")
    func choosesTodayWhenForecastsAreOutOfOrder() throws {
        let now = Date()
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: now))
        try withStore { store, _ in
            let days = [day(tomorrow, high: -3, low: -10, kind: .snow), day(now, high: 18, low: 10, kind: .rain)]
            let outcome = store.recordToday(from: bundle(now, days: days), placeName: "QA", latitude: 35, now: now)
            let result = try #require(outcome.recordedResult)
            let orb = try #require(store.orbs[DailyOrb.key(for: now)])
            #expect(result.isFirstToday)
            #expect(orb.kind == .rain)
            #expect(orb.tempMax == 18 && orb.tempMin == 10)
            #expect(orb.precipProbability == 70)
        }
    }

    @Test("欠測後に日別予報が回復すれば新規記録し一度だけ初回イベントを返す")
    func recoveryCreatesMissingToday() throws {
        let now = Date()
        try withStore { store, defaults in
            #expect(store.recordToday(from: bundle(now, days: []), placeName: "QA", latitude: 35, now: now).recordedResult == nil)
            let weather = bundle(now, days: [day(now, high: 0, low: -8)])
            let result = try #require(store.recordToday(from: weather, placeName: "QA", latitude: 35, now: now).recordedResult)
            #expect(result.isFirstToday)
            #expect(result.streak == 1)
            #expect(store.revision == 1)
            #expect(store.orbs[DailyOrb.key(for: now)]?.tempMax == 0)
            for defaults in defaults {
                let data = try #require(defaults.data(forKey: Self.storageKey))
                #expect(try JSONDecoder().decode([String: DailyOrb].self, from: data) == store.orbs)
            }
            let again = try #require(store.recordToday(from: weather, placeName: "QA", latitude: 35, now: now).recordedResult)
            #expect(!again.isFirstToday)
            #expect(again.streak == 1)
        }
    }

    @Test("既存当日を保持した後の回復は通常更新で初回獲得扱いにしない")
    func recoveryUpdatesPreservedToday() throws {
        let now = Date()
        let original = legacyOrb(now)
        try withStore(seed: [original.dateKey: original]) { store, _ in
            _ = store.recordToday(from: bundle(now, days: []), placeName: "QA", latitude: 35, now: now)
            let result = try #require(store.recordToday(from: bundle(now, days: [day(now, high: 19, low: 7)]), placeName: "Recovered QA", latitude: -33, now: now).recordedResult)
            #expect(!result.isFirstToday)
            #expect(store.revision == 1)
            #expect(store.orbs[original.dateKey]?.tempMax == 19)
            #expect(store.orbs[original.dateKey]?.placeName == "Recovered QA")
        }
    }

    @Test("同じ地点の光は夜に開き直しても残り、翌朝の同じ予報には別の風景が入る")
    func recordedLightSurvivesReloadAndTheLandscapeChangesTomorrow() throws {
        let calendar = Calendar.current
        let morning = try #require(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: Date()))
        let night = try #require(calendar.date(bySettingHour: 22, minute: 0, second: 0, of: morning))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: morning))
        try withStore { store, defaults in
            let daytime = bundle(morning, days: [day(morning, high: 15, low: 6)])
            _ = store.recordToday(from: daytime, placeName: "QA", latitude: 35, now: morning)
            let first = try #require(store.orb(for: morning))
            let reopened = OrbStore(stores: defaults)
            let later = bundle(night, days: [day(night, high: 17, low: 5)], isDay: false)
            _ = reopened.recordToday(from: later, placeName: "QA", latitude: 35, now: night)
            let refreshed = try #require(reopened.orb(for: night))
            #expect(refreshed.timeOfDay == .day && refreshed.tempMax == 17)
            #expect(OrbView(orb: refreshed).landscapeName == OrbView(orb: first).landscapeName)
            let next = bundle(tomorrow, days: [day(tomorrow, high: 17, low: 5)])
            _ = reopened.recordToday(from: next, placeName: "QA", latitude: 35, now: tomorrow)
            let nextOrb = try #require(reopened.orb(for: tomorrow))
            #expect(nextOrb.kind == refreshed.kind && nextOrb.timeOfDay == refreshed.timeOfDay)
            #expect(OrbView(orb: nextOrb).landscapeName != OrbView(orb: refreshed).landscapeName)
            #expect(reopened.orb(for: morning) == refreshed && reopened.orbs.count == 2)
        }
    }

    @Test("3日あけた晴れは直前の実写と重ならず、同日の再取得・再起動・バックアップ復元で固定")
    func returningAfterThreeDaysKeepsADifferentPhotograph() throws {
        let firstDate = Date()
        let returnDate = try #require(Calendar.current.date(byAdding: .day, value: 3, to: firstDate))
        try withStore { store, defaults in
            let firstWeather = bundle(firstDate, days: [day(firstDate, high: 16, low: 5, kind: .clear)])
            _ = store.recordToday(from: firstWeather, placeName: "QA", latitude: 35, now: firstDate)
            let first = try #require(store.orb(for: firstDate))
            let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as? [String: Any])
            #expect(json["usesAlternateLandscape"] == nil)

            let weather = bundle(returnDate, days: [day(returnDate, high: 16, low: 5, kind: .clear)])
            _ = store.recordToday(from: weather, placeName: "QA", latitude: 35, now: returnDate)
            let returned = try #require(store.orb(for: returnDate))
            #expect(returned.usesAlternateLandscape == true && returned.landscapeName != first.landscapeName)
            let again = OrbStore(stores: defaults)
            _ = again.recordToday(from: weather, placeName: "QA", latitude: 35, now: returnDate)
            #expect(again.orb(for: returnDate) == returned)
            let backup = try again.exportBackupData()
            try withStore { imported, restoredStores in
                _ = try imported.importBackupData(backup)
                #expect(OrbStore(stores: restoredStores).orb(for: returnDate)?.landscapeName == returned.landscapeName)
                #expect(imported.orb(for: firstDate) == first)
            }
        }
    }

    @Test("昼に記録した空玉も、同じ日の満月の夜には水晶になる")
    func fullMoonCanUpgradeTheFirstRecordedSky() throws {
        let calendar = Calendar.current
        let night = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 21)))
        let morning = try #require(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: night))
        #expect(MoonPhase.on(night) == .fullMoon)
        try withStore { store, _ in
            let days = [day(morning, high: 16, low: 5, kind: .clear)]
            _ = store.recordToday(from: bundle(morning, days: days), placeName: "QA", latitude: 35, now: morning)
            #expect(store.orb(for: morning)?.isMilestone == false)
            _ = store.recordToday(from: bundle(night, days: days, isDay: false), placeName: "QA", latitude: 35, now: night)
            let crystal = try #require(store.orb(for: night))
            #expect(crystal.isMilestone && crystal.timeOfDay == .day)
        }
    }

    @Test("復元した当日の時間帯と水晶を引き継ぎ、予報の訂正や地点変更には追随する")
    func refreshPreservesRestoredMaterialAndHonorsPlaceChanges() throws {
        let now = Date()
        let original = legacyOrb(now)
        try withStore(seed: [original.dateKey: original]) { store, _ in
            let revised = bundle(now, days: [day(now, high: 19, low: 7, kind: .snow)])
            _ = store.recordToday(from: revised, placeName: original.placeName, latitude: -33, now: now)
            let samePlace = try #require(store.orb(for: now))
            #expect(samePlace.timeOfDay == .dusk && samePlace.isMilestone)
            #expect(samePlace.kind == .snow && samePlace.tempMax == 19)
            _ = store.recordToday(from: revised, placeName: "Another QA", latitude: 35, now: now)
            let otherPlace = try #require(store.orb(for: now))
            #expect(otherPlace.timeOfDay == .day && otherPlace.hemisphere == .northern)
            #expect(otherPlace.placeName == "Another QA" && store.orbs.count == 1)
        }
    }

    @Test("NaN・無限大・整数化不能な極値・逆転した最高最低では既存を保持し未作成も維持")
    func invalidExtremaNeverModifyStores() throws {
        let now = Date()
        let invalid: [Double] = [.nan, .infinity, -.infinity, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, Double(Int.max), -Double(Int.max), 6e18, -6e18]
        var extrema = invalid.flatMap { value in [(value, -5.0), (20.0, value)] }
        extrema.append((5, 10))
        for seeded in [false, true] {
            let original = legacyOrb(now)
            try withStore(seed: seeded ? [original.dateKey: original] : [:]) { store, defaults in
                let before = store.orbs
                let saved = defaults.map { $0.data(forKey: Self.storageKey) }
                for (high, low) in extrema {
                    let outcome = store.recordToday(from: bundle(now, days: [day(now, high: high, low: low)]), placeName: "Invalid QA", latitude: 35, now: now)
                    #expect(outcome == .waitingForDailyForecast(hasExistingOrb: seeded))
                    #expect(store.orbs == before)
                    #expect(store.revision == 0)
                    #expect(defaults.map { $0.data(forKey: Self.storageKey) } == saved)
                }
            }
        }
    }

    @Test("0度・氷点下とバックアップの上下限は正確に記録し、範囲外では以前の値を保つ")
    func safeExtremaRetainExactValues() throws {
        let now = Date()
        try withStore { store, _ in
            for (high, low) in [(0.0, 0.0), (0, -8), (-1, -12), (56.7, -89.2), (70, -100)] {
                let outcome = store.recordToday(from: bundle(now, days: [day(now, high: high, low: low)]), placeName: "QA", latitude: 35, now: now)
                #expect(outcome.recordedResult != nil)
                let orb = try #require(store.orbs[DailyOrb.key(for: now)])
                #expect(orb.tempMax == high && orb.tempMin == low)
                for unit in UnitSystem.allCases {
                    #expect(Int(exactly: unit.convert(orb.tempMax).rounded()) != nil)
                    #expect(Int(exactly: unit.convert(orb.tempMin).rounded()) != nil)
                }
            }
            let before = store.orbs
            for (high, low) in [(71.0, 0.0), (0, -101)] {
                let forecast = bundle(now, days: [day(now, high: high, low: low)])
                #expect(store.recordToday(from: forecast, placeName: "QA", latitude: 35, now: now)
                        == .waitingForDailyForecast(hasExistingOrb: true))
                #expect(store.orbs == before)
            }
        }
    }

    @Test("日別降水確率の欠測だけでは記録を拒まずnilを保存")
    func optionalPrecipitationDoesNotBlockRecording() throws {
        let now = Date()
        try withStore { store, defaults in
            let forecast = DayForecast(id: 0, date: now, kind: .rain, tempMax: 18, tempMin: 7, precipitationProbability: nil)
            let outcome = store.recordToday(from: bundle(now, days: [forecast]), placeName: "QA", latitude: 35, now: now)
            #expect(outcome.recordedResult != nil)
            #expect(store.orbs[DailyOrb.key(for: now)]?.precipProbability == nil)
            let data = try #require(defaults[0].data(forKey: Self.storageKey))
            #expect(try JSONDecoder().decode([String: DailyOrb].self, from: data) == store.orbs)
        }
    }

    @Test("地点の当日予報を選び保存キーは端末日付の既存規則を維持")
    func forecastDayAndDeviceStorageDayStayDistinct() throws {
        let now = try #require(ISO8601DateFormatter().date(from: "2026-11-05T15:30:00Z"))
        for zoneID in ["Asia/Tokyo", "America/New_York", "Pacific/Kiritimati", "Pacific/Honolulu"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zoneID))
            let today = calendar.startOfDay(for: now)
            let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: today))
            let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
            try withStore { store, _ in
                let others = [day(tomorrow, high: 30, low: 20), day(yesterday, high: -1, low: -5)]
                #expect(store.recordToday(from: bundle(now, days: others, zone: zoneID), placeName: "QA", latitude: 35, now: now) == .waitingForDailyForecast(hasExistingOrb: false))
                let days = others + [day(today, high: 12, low: 3, kind: .rain)]
                #expect(store.recordToday(from: bundle(now, days: days, zone: zoneID), placeName: "QA", latitude: 35, now: now).recordedResult != nil)
                #expect(Set(store.orbs.keys) == [DailyOrb.key(for: now)])
                #expect(store.orbs[DailyOrb.key(for: now)]?.tempMax == 12)
                #expect(store.orbs[DailyOrb.key(for: now)]?.kind == .rain)
            }
        }
    }

    @Test("当日未作成なら連続日数は増えず回復後のみ7日目の節目になる")
    func missingForecastDoesNotAdvanceStreak() throws {
        let now = Date()
        var previous: [String: DailyOrb] = [:]
        for offset in 1...6 {
            let date = try #require(Calendar.current.date(byAdding: .day, value: -offset, to: now))
            let orb = legacyOrb(date)
            previous[orb.dateKey] = orb
        }
        try withStore(seed: previous) { store, defaults in
            let saved = defaults.map { $0.data(forKey: Self.storageKey) }
            #expect(store.streak == 0)
            #expect(store.recordToday(from: bundle(now, days: []), placeName: "QA", latitude: 35, now: now).recordedResult == nil)
            #expect(store.streak == 0)
            #expect(store.orbs == previous)
            #expect(defaults.map { $0.data(forKey: Self.storageKey) } == saved)
            let result = try #require(store.recordToday(from: bundle(now, days: [day(now, high: 12, low: 3)]), placeName: "QA", latitude: 35, now: now).recordedResult)
            #expect(result.streak == 7)
            #expect(result.isMilestone)
            #expect(store.streak == 7)
        }
    }

    @Test("旧JSONの欠けた追加フィールドを従来どおり読み込み欠測時は原バイトを保持")
    func legacyJSONSurvivesMissingForecast() throws {
        let now = Date()
        let key = DailyOrb.key(for: now)
        let json = Data("""
        {"\(key)":{"dateKey":"\(key)","kind":"rain","tempMax":18,"tempMin":10,"humidity":60,"placeName":"Legacy QA"}}
        """.utf8)
        try withStore { _, defaults in
            defaults.forEach { $0.set(json, forKey: Self.storageKey) }
            let store = OrbStore(stores: defaults)
            let orb = try #require(store.orbs[key])
            #expect(orb.timeOfDay == .day)
            #expect(orb.hemisphere == .northern)
            #expect(!orb.isMilestone)
            #expect(orb.precipProbability == nil)
            #expect(store.recordToday(from: bundle(now, days: []), placeName: "QA", latitude: -33, now: now) == .waitingForDailyForecast(hasExistingOrb: true))
            #expect(defaults.allSatisfy { $0.data(forKey: Self.storageKey) == json })
            let archive = try store.exportBackupData()
            #expect(try OrbBackupCodec.decode(archive).schemaVersion == 1)
            #expect(try OrbBackupCodec.decode(archive).orbs == [key: orb])
            let later = bundle(now, days: [day(now, high: 19, low: 8, kind: .rain)], isDay: false)
            _ = store.recordToday(from: later, placeName: "Legacy QA", latitude: 35, now: now)
            let updated = try #require(OrbStore(stores: defaults).orb(for: now))
            #expect(OrbView(orb: updated).landscapeName == OrbView(orb: orb).landscapeName)
            #expect(updated.timeOfDay == .day && updated.tempMax == 19)
        }
    }

    @Test("欠測は復元プレビューのrevisionを無効化せず旧schemaの復元も継続できる")
    func missingForecastDoesNotInvalidateBackupPreview() throws {
        let now = Date()
        let orb = legacyOrb(now)
        let archive = try OrbBackupCodec.encode(orbs: [orb.dateKey: orb])
        try withStore { store, defaults in
            let preview = try store.previewBackupImport(archive)
            let revision = store.revision
            _ = store.recordToday(from: bundle(now, days: []), placeName: "QA", latitude: 35, now: now)
            #expect(try store.importBackupData(archive, expectedRevision: revision) == preview)
            #expect(store.orbs == [orb.dateKey: orb])
            #expect(store.revision == revision + 1)
            for defaults in defaults {
                let data = try #require(defaults.data(forKey: Self.storageKey))
                #expect(try JSONDecoder().decode([String: DailyOrb].self, from: data) == store.orbs)
            }
        }
    }

    @Test("待機後の旧schema復元は当日有無の説明へ反映し初回・既存の双方で矛盾しない")
    func waitingPresentationFollowsRestoredToday() throws {
        let now = Date()
        let key = DailyOrb.key(for: now)
        // Added fields are absent, as in old version-1 backups.
        let archive = Data("""
        {"schemaVersion":1,"exportedAt":"2026-11-09T12:00:00Z","orbs":{"\(key)":{"dateKey":"\(key)","kind":"rain","tempMax":18,"tempMin":10,"humidity":60,"placeName":"Restored QA"}}}
        """.utf8)
        for existing in [false, true] {
            let original = legacyOrb(now)
            try withStore(seed: existing ? [key: original] : [:]) { store, defaults in
                let outcome = store.recordToday(from: bundle(now, days: []), placeName: "QA", latitude: 35, now: now)
                #expect(outcome == .waitingForDailyForecast(hasExistingOrb: existing))
                let feedback = OrbRecordingFeedback(outcome: outcome, streakRemindersEnabled: true)
                let pending = OrbWaitingSnapshot(presentation: try #require(feedback.waiting), primaryPlaceID: "home", now: now)
                #expect(pending.visible(pageID: "home", primaryPlaceID: "home", now: now, hasTodayOrb: store.orb(for: now) != nil)?.hasExistingOrb == existing)
                let revision = store.revision
                let preview = try store.previewBackupImport(archive)
                #expect(try store.importBackupData(archive, expectedRevision: revision) == preview)
                #expect(pending.visible(pageID: "home", primaryPlaceID: "home", now: now, hasTodayOrb: store.orb(for: now) != nil)?.hasExistingOrb == true)
                let restored = try #require(store.orb(for: now))
                #expect(restored.placeName == "Restored QA")
                #expect(restored.timeOfDay == .day && restored.hemisphere == .northern)
                let saved = defaults.map { $0.data(forKey: Self.storageKey) }
                let afterRestoreRevision = store.revision
                #expect(store.recordToday(from: bundle(now, days: []), placeName: "QA", latitude: 35, now: now) == .waitingForDailyForecast(hasExistingOrb: true))
                #expect(store.orb(for: now) == restored)
                #expect(store.revision == afterRestoreRevision)
                #expect(defaults.map { $0.data(forKey: Self.storageKey) } == saved)
            }
        }
    }

    @Test("欠測は保存先間の内容差も同期せず読み込み時の既存優先順位を維持")
    func missingForecastDoesNotRewriteDifferentDestinations() throws {
        let now = Date()
        try withStore { _, defaults in
            let primary = legacyOrb(now)
            let other = DailyOrb(dateKey: primary.dateKey, kind: .snow, tempMax: 1, tempMin: -8, humidity: 80, precipProbability: 90, placeName: "Other QA")
            defaults[0].set(try JSONEncoder().encode([primary.dateKey: primary]), forKey: Self.storageKey)
            defaults[1].set(try JSONEncoder().encode([other.dateKey: other]), forKey: Self.storageKey)
            let saved = defaults.map { $0.data(forKey: Self.storageKey) }
            let store = OrbStore(stores: defaults)
            #expect(store.orbs == [primary.dateKey: primary])
            _ = store.recordToday(from: bundle(now, days: []), placeName: "QA", latitude: 35, now: now)
            #expect(store.orbs == [primary.dateKey: primary])
            #expect(defaults.map { $0.data(forKey: Self.storageKey) } == saved)
            #expect(store.revision == 0)
        }
    }

    @Test("月の振り返りは一日分で月全体を決めつけず、雪の空玉はその月の最初の記録を使う")
    func monthlyHighlightsUseOnlyRecordedDays() throws {
        func orb(_ key: String, _ kind: WeatherKind) -> DailyOrb {
            DailyOrb(dateKey: key, kind: kind, tempMax: 3, tempMin: -2, humidity: 60,
                     precipProbability: 30, placeName: "QA", isMilestone: false)
        }
        let old = orb("2026-11-30", .snow)
        let sunny = orb("2026-12-01", .clear)
        let early = orb("2026-12-03", .snow)
        let late = orb("2026-12-25", .snow)
        let december = try #require(sunny.date)
        try withStore(seed: [old.id: old, sunny.id: sunny]) { store, _ in
            let summary = try #require(store.summary(forMonthOf: december))
            #expect(summary.highlight == .firstOrb)
        }
        let orbs = [late, old, sunny, early]
        try withStore(seed: Dictionary(uniqueKeysWithValues: orbs.map { ($0.id, $0) })) { store, _ in
            let summary = try #require(store.summary(forMonthOf: december))
            let day = try #require(early.date)
            #expect(summary.highlight == .firstSnow(day))
            #expect(summary.orbCount == 3 && store.revision == 0)
        }
    }

    private func withStore(seed: [String: DailyOrb] = [:], _ body: (OrbStore, [UserDefaults]) throws -> Void) throws {
        let names = (0..<2).map { "Soradama.OrbMissing.Tests.\(UUID().uuidString).\($0)" }
        let defaults = try names.map { try #require(UserDefaults(suiteName: $0)) }
        defer { for (name, store) in zip(names, defaults) { store.removePersistentDomain(forName: name) } }
        if !seed.isEmpty {
            let data = try JSONEncoder().encode(seed)
            defaults.forEach { $0.set(data, forKey: Self.storageKey) }
        }
        try body(OrbStore(stores: defaults), defaults)
    }

    private func legacyOrb(_ date: Date) -> DailyOrb {
        DailyOrb(dateKey: DailyOrb.key(for: date), kind: .rain, tempMax: 21, tempMin: 11, humidity: 63,
                 precipProbability: 75, placeName: "Original QA", isMilestone: true, timeOfDay: .dusk, hemisphere: .southern)
    }

    private func day(_ date: Date, high: Double, low: Double, kind: WeatherKind = .cloudy) -> DayForecast {
        DayForecast(id: Int(date.timeIntervalSince1970), date: date, kind: kind, tempMax: high, tempMin: low, precipitationProbability: 70)
    }

    private func bundle(_ now: Date, days: [DayForecast], zone: String = TimeZone.current.identifier, isDay: Bool = true) -> WeatherBundle {
        WeatherBundle(fetchedAt: now, timeZoneID: zone, temperature: 15, apparentTemperature: 15,
            kind: .clear, isDay: isDay, humidity: 50, windSpeed: 3, windDirection: 0, pressure: 1013,
            uvIndex: nil, visibility: nil, sunrise: now.addingTimeInterval(-7200), sunset: now.addingTimeInterval(7200), hours: [], days: days)
    }
}

/// Integration fixtures never access standard defaults or the real App Group.
@MainActor @Suite(.serialized) struct OrbPersistenceIntegrationTests {
    private let key = "soradama.dailyOrbs"
    private func fixtures(_ body: ([UserDefaults], [String]) throws -> Void) throws {
        let names = (0..<2).map { "Soradama.Integration.QA.\(UUID().uuidString).\($0)" }
        let stores = try names.map { try #require(UserDefaults(suiteName: $0)) }
        defer { for (name, store) in zip(names, stores) { store.removePersistentDomain(forName: name) } }
        try body(stores, names)
    }
    private func date(_ day: Int, hour: Int = 12) throws -> Date {
        try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)))
    }
    private func weather(_ now: Date, missing: Bool = false, high: Double = 21, humidity: Double = 50, precipitation: Double? = 70) -> WeatherBundle {
        WeatherBundle(fetchedAt: now, timeZoneID: TimeZone.current.identifier, temperature: 15, apparentTemperature: 15,
          kind: .clear, isDay: true, humidity: humidity, windSpeed: 3, windDirection: 0, pressure: 1013,
          uvIndex: nil, visibility: nil, sunrise: now.addingTimeInterval(-7200), sunset: now.addingTimeInterval(7200), hours: [],
          days: missing ? [] : [DayForecast(id: 0, date: now, kind: .rain, tempMax: high, tempMin: 8, precipitationProbability: precipitation)])
    }
    @Test("保存→別reader→再ロード→復元→欠測保持→回復を専用2suiteで検証")
    func persistenceChain() throws {
        let now = try date(9, hour: 7)
        try fixtures { stores, names in
            let writer = OrbStore(stores: stores)
            #expect(writer.recordToday(from: weather(now), placeName: "Synthetic Home", latitude: 0, now: now).recordedResult != nil)
            let written = try #require(stores[0].data(forKey: key))
            #expect(stores[1].data(forKey: key) == written)
            let groupReader = OrbStore(stores: [try #require(UserDefaults(suiteName: names[1]))])
            #expect(groupReader.orbs == writer.orbs)
            let reloaded = OrbStore(stores: try names.map { try #require(UserDefaults(suiteName: $0)) })
            #expect(reloaded.orbs == writer.orbs)
            #expect(reloaded.revision == 0) // revision is intentionally process-local.
            let backup = try reloaded.exportBackupData()
            #expect(try OrbBackupCodec.decode(backup).schemaVersion == 1)
            _ = writer.recordToday(from: weather(now, high: 29), placeName: "Changed Synthetic Home", latitude: 0, now: now)
            let preview = try writer.previewBackupImport(backup)
            #expect(try writer.importBackupData(backup, expectedRevision: writer.revision) == preview)
            #expect(writer.orbs == reloaded.orbs)
            let restoredBytes = stores.map { $0.data(forKey: key) }; let revision = writer.revision
            #expect(writer.recordToday(from: weather(now, missing: true), placeName: "Other", latitude: 0, now: now) == .waitingForDailyForecast(hasExistingOrb: true))
            #expect(stores.map { $0.data(forKey: key) } == restoredBytes)
            #expect(writer.revision == revision)
            let evening = try date(9, hour: 22)
            let recovery = try #require(writer.recordToday(from: weather(evening, high: 24), placeName: "Recovered", latitude: 0, now: evening).recordedResult)
            #expect(!recovery.isFirstToday)
            let atNight = OrbStore(stores: [stores[1]])
            let sameDay = try #require(atNight.orb(for: now))
            #expect(atNight.orbs.count == 1 && sameDay.tempMax == 24)
            let midnight = try date(10, hour: 0)
            let next = try #require(writer.recordToday(from: weather(midnight, high: 17), placeName: "Home",
                                                       latitude: 0, now: midnight).recordedResult)
            let reopened = OrbStore(stores: stores)
            #expect(next.isFirstToday && reopened.orbs.count == 2)
            #expect(reopened.orb(for: evening) == sameDay)
            #expect(reopened.orb(for: midnight)?.tempMax == 17)
        }
    }
    @Test("翌日欠測は未作成、翌々日回復も前日補完せず連続は1へ")
    func missingDayNeverBackfills() throws {
        let first = try date(9, hour: 23), missing = try date(10), recovered = try date(11)
        try fixtures { stores, _ in
            let writer = OrbStore(stores: stores)
            _ = writer.recordToday(from: weather(first), placeName: "Home", latitude: 0, now: first)
            let bytes = stores.map { $0.data(forKey: key) }
            let resumed = OrbStore(stores: stores)
            #expect(resumed.recordToday(from: weather(missing, missing: true), placeName: "Home", latitude: 0, now: missing) == .waitingForDailyForecast(hasExistingOrb: false))
            #expect(stores.map { $0.data(forKey: key) } == bytes)
            let result = try #require(resumed.recordToday(from: weather(recovered), placeName: "Home", latitude: 0, now: recovered).recordedResult)
            #expect(result.streak == 1)
            #expect(resumed.orb(for: missing) == nil)
            #expect(Set(resumed.orbs.keys) == [DailyOrb.key(for: first), DailyOrb.key(for: recovered)])
        }
    }
    @Test("同一readerは保存/復元を自動再読込しない既存制約を再現")
    func longLivedReaderStaysStale() throws {
        let now = try date(9)
        try fixtures { stores, _ in
            let writer = OrbStore(stores: stores), reader = OrbStore(stores: [stores[1]])
            _ = writer.recordToday(from: weather(now), placeName: "Home", latitude: 0, now: now)
            #expect(reader.orbs.isEmpty)
            #expect(OrbStore(stores: [stores[1]]).orb(for: now) != nil)
            let backup = try writer.exportBackupData()
            _ = writer.recordToday(from: weather(now, high: 29), placeName: "Changed", latitude: 0, now: now)
            let secondReader = OrbStore(stores: [stores[1]])
            try writer.importBackupData(backup)
            #expect(secondReader.orb(for: now)?.tempMax == 29)
            #expect(OrbStore(stores: [stores[1]]).orb(for: now)?.tempMax == 21)
        }
    }
    @Test("バックアップに収まらない予報で新しい空玉を作らず、同日の有効な記録も上書きしない")
    func rejectUnexportableRecords() throws {
        let now = try date(9)
        try fixtures { stores, _ in
            let writer = OrbStore(stores: stores)
            let invalid = [
                (weather(now, high: 100), "Home"),
                (weather(now, humidity: 101), "Home"),
                (weather(now, precipitation: -1), "Home"),
                (weather(now, precipitation: 101), "Home"),
                (weather(now), "  "),
                (weather(now), String(repeating: "x", count: 257))
            ]
            for hasExisting in [false, true] {
                if hasExisting {
                    let good = weather(now, high: 70, humidity: 100, precipitation: nil)
                    try #require(writer.recordToday(from: good, placeName: "Home", latitude: 0, now: now).recordedResult != nil)
                }
                let before = stores.map { $0.data(forKey: key) }
                let revision = writer.revision
                let collection = writer.orbs
                for (forecast, name) in invalid {
                    let outcome = writer.recordToday(from: forecast, placeName: name, latitude: 0, now: now)
                    #expect(outcome == .waitingForDailyForecast(hasExistingOrb: hasExisting))
                }
                #expect(writer.revision == revision && writer.orbs == collection)
                #expect(stores.map { $0.data(forKey: key) } == before)
                let exported = try writer.exportBackupData()
                #expect(try OrbBackupCodec.decode(exported).orbs == collection)
            }
        }
    }

    /// 旧版で既に書かれたレコードは、現行の記録入口を通さず復元する。
    private func loadLegacyOrb(_ now: Date, stores: [UserDefaults], high: Double = 21, humidity: Double = 50,
                               probability: Double = 70, name: String = "Synthetic") throws -> OrbStore {
        let orb = DailyOrb(dateKey: DailyOrb.key(for: now), kind: .rain, tempMax: high, tempMin: 8,
                           humidity: humidity, precipProbability: probability, placeName: name)
        let data = try JSONEncoder().encode([orb.dateKey: orb])
        for store in stores { store.set(data, forKey: key) }
        return OrbStore(stores: stores)
    }

    @Test("旧版で保存された範囲外の気温は、書き出しと復元時に拒否して原本を保つ")
    func existingBackupRangeMismatch() throws {
        let now = try date(9)
        try fixtures { stores, _ in
            let valid = OrbStore(stores: [])
            _ = valid.recordToday(from: weather(now), placeName: "Home", latitude: 0, now: now)
            let goodBackup = try valid.exportBackupData()
            let otherDay = try date(10)
            let writer = try loadLegacyOrb(otherDay, stores: stores, high: 100)
            #expect(throws: (any Error).self) { _ = try writer.exportBackupData() }
            #expect(throws: (any Error).self) { _ = try writer.previewBackupImport(goodBackup) }
            let bytes = stores.map { $0.data(forKey: key) }
            #expect(throws: (any Error).self) { _ = try writer.importBackupData(goodBackup) }
            #expect(stores.map { $0.data(forKey: key) } == bytes)
        }
    }
    @Test("保存済み湿度や地点名が検証範囲外ならバックアップできない現状を保持する")
    func existingBackupMetadataMismatch() throws {
        let now = try date(9)
        for (humidity, name) in [(101.0, "Synthetic"), (50.0, "   ")] {
            try fixtures { stores, _ in
                let writer = try loadLegacyOrb(now, stores: stores, humidity: humidity, name: name)
                let before = stores.map { $0.data(forKey: key) }
                #expect(throws: OrbBackupError.invalidOrbData) { _ = try writer.exportBackupData() }
                #expect(stores.map { $0.data(forKey: key) } == before)
            }
        }
    }
    @Test("保存された不正な降水確率はバックアップで拒否される")
    func existingBackupPrecipitationMismatch() throws {
        let now = try date(9)
        for probability in [-1.0, 101.0] {
            try fixtures { stores, _ in
                let writer = try loadLegacyOrb(now, stores: stores, probability: probability)
                #expect(writer.orb(for: now)?.precipProbability == probability)
                let before = stores.map { $0.data(forKey: key) }
                #expect(throws: OrbBackupError.invalidOrbData) { _ = try writer.exportBackupData() }
                #expect(stores.map { $0.data(forKey: key) } == before)
            }
        }
    }
    @Test("ホーム地点の共有更新は空玉JSONを変更せず待機表示は元ホームに限定")
    func homeTransition() throws {
        let now = try date(9)
        try fixtures { stores, _ in
            let writer = OrbStore(stores: stores)
            _ = writer.recordToday(from: weather(now), placeName: "Home", latitude: 0, now: now)
            let before = stores.map { $0.data(forKey: key) }
            let a = SavedPlace(name: "QA A", detail: "Synthetic", latitude: 0, longitude: 0)
            let b = SavedPlace(name: "QA B", detail: "Synthetic", latitude: 1, longitude: 1)
            SharedStore.savePrimaryLocation(PrimaryLocationPreference(mode: .selectedCity, place: a), to: stores)
            let pending = OrbWaitingSnapshot(presentation: .init(hasExistingOrb: true), primaryPlaceID: a.id, now: now)
            SharedStore.savePrimaryLocation(PrimaryLocationPreference(mode: .selectedCity, place: b), to: stores)
            #expect(SharedStore.lastPlace(from: [stores[1]]) == b)
            #expect(stores.map { $0.data(forKey: key) } == before)
            #expect(pending.visible(pageID: a.id, primaryPlaceID: b.id, now: now, hasTodayOrb: true) == nil)
            #expect(pending.visible(pageID: b.id, primaryPlaceID: b.id, now: now, hasTodayOrb: true) == nil)
            #expect(pending.visible(pageID: a.id, primaryPlaceID: a.id, now: pending.expiresAt, hasTodayOrb: false) == nil)
        }
    }
}

@MainActor struct OrbDayBoundaryTests {
    @Test("単一nowで月末空玉・streak・月件数を揃え翌月未記録を0へ")
    func consistentMonthBoundary() throws {
        let before = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 23, minute: 59, second: 59)))
        let after = before.addingTimeInterval(1)
        let name = "Soradama.Boundary.QA.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = DailyOrb.key(for: before)
        let orb = DailyOrb(dateKey: key, kind: .rain, tempMax: 21, tempMin: 8, humidity: 50, precipProbability: 70, placeName: "Synthetic")
        defaults.set(try JSONEncoder().encode([key: orb]), forKey: "soradama.dailyOrbs")
        let store = OrbStore(stores: [defaults])
        #expect(store.orb(for: before) == orb)
        #expect(store.streak(at: before) == 1)
        #expect(store.count(inMonthOf: before) == 1)
        #expect(store.orb(for: after) == nil)
        #expect(store.streak(at: after) == 0)
        #expect(store.count(inMonthOf: after) == 0)
    }
    @Test("日次Timelineは4タイムゾーンとDSTの23/25時間日でも各午前0時へ進む")
    func midnightScheduleAcrossDST() throws {
        for zone in ["Asia/Tokyo", "America/New_York", "Pacific/Kiritimati", "Pacific/Honolulu"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zone))
            for (month, day) in [(3, 7), (10, 31)] {
                let start = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 23)))
                let entries = Array(OrbDayTimelineSchedule(calendar: calendar).entries(from: start, mode: .normal).prefix(4))
                #expect(entries[0] == start)
                for i in 1..<entries.count {
                    #expect(entries[i] == calendar.dateInterval(of: .day, for: entries[i-1])?.end)
                    #expect(calendar.component(.hour, from: entries[i]) == 0)
                    #expect(entries[i] > entries[i-1])
                }
                if zone == "America/New_York" {
                    #expect(entries[2].timeIntervalSince(entries[1]) == (month == 3 ? 23 : 25) * 3600)
                }
            }
        }
    }
}
