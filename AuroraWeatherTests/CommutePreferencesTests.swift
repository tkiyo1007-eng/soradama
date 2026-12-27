import Foundation
import Testing
@testable import AuroraWeather

struct CommutePreferencesTests {
    @Test("中サイズの時刻と背景だけを保存し、旧利用者の地点と単位を保持する")
    func persistence() throws {
        let suite = "CommutePreferencesTests.\(UUID().uuidString)"
        let app = try #require(UserDefaults(suiteName: suite))
        let widget = try #require(UserDefaults(suiteName: suite))
        defer { app.removePersistentDomain(forName: suite) }
        app.set("existing", forKey: SharedStore.lastPlaceKey)
        SharedStore.saveUnits(.fahrenheit, to: [app])
        #expect(CommutePreferences.load(from: widget) == CommutePreferences(first: 8, second: 18, theme: .standard))
        #expect(widget.object(forKey: CommutePreferences.storageKey) == nil)
        for theme in CommuteTheme.allCases {
            let settings = CommutePreferences(first: 23, second: 0, theme: theme)
            #expect(settings.save(to: app))
            #expect(CommutePreferences.load(from: widget) == settings)
        }
        #expect(widget.string(forKey: SharedStore.lastPlaceKey) == "existing")
        #expect(SharedStore.units(from: [widget]) == .fahrenheit)
    }

    @Test("重複・範囲外の時刻は保存せず、破損した設定は読み取り時に上書きしない")
    func invalidData() throws {
        let suite = "CommutePreferencesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let existing = CommutePreferences(first: 7, second: 19, theme: .winter)
        #expect(!existing.save(to: nil))
        #expect(existing.save(to: defaults))
        for (first, second) in [(-1, 0), (2, 2), (0, 24)] {
            #expect(!CommutePreferences(first: first, second: second).save(to: defaults))
            #expect(CommutePreferences.load(from: defaults) == existing)
        }
        for data in [Data([0xff]), try JSONEncoder().encode(CommutePreferences(first: 4, second: 4))] {
            defaults.set(data, forKey: CommutePreferences.storageKey)
            #expect(CommutePreferences.load(from: defaults) == CommutePreferences())
            #expect(defaults.data(forKey: CommutePreferences.storageKey) == data)
        }
    }

    private func at(_ hour: Double) -> Date {
        // 日本時間2026年12月17日0時を起点にした、端末のタイムゾーンに依存しない予報。
        Date(timeIntervalSince1970: 1_797_433_200 + hour * 3600)
    }

    private func row(_ hour: Int, chance: Double? = nil) -> HourForecast {
        HourForecast(id: hour, date: at(Double(hour)), temperature: 7, kind: .cloudy,
                     isDay: true, precipitationProbability: chance)
    }

    private func sample(_ now: Date, _ hours: [HourForecast], zone: String = "Asia/Tokyo") -> WeatherBundle {
        WeatherBundle(fetchedAt: now, timeZoneID: zone, temperature: 12, apparentTemperature: 12,
                      kind: .clear, isDay: true, humidity: 55, windSpeed: 2, windDirection: 90,
                      pressure: 1010, uvIndex: nil, visibility: nil, sunrise: now, sunset: now,
                      hours: hours, days: [])
    }

    @Test("時刻を変えてもホームは8・12・18時。中サイズは次の指定時刻順で、その後1時間の確率を使う")
    func independentSchedule() throws {
        let now = at(14)
        var weather = sample(now, [row(18), row(21), row(22, chance: 70), row(32)])
        weather.additionalMorningHours = [row(36), row(37, chance: 0)]
        let pref = CommutePreferences(first: 12, second: 21, theme: .spring)
        let pair = try #require(OutingForecast(weather: weather, now: now, live: true, preferences: pref)?.commuteStops)
        #expect(pair.map(\.date) == [at(21), at(36)])
        #expect(pair.map(\.tomorrow) == [false, true])
        #expect(pair.map(\.probability) == [70, 0])
        let home = try #require(OutingForecast(weather: weather, now: now, live: true))
        #expect(home.stops.map(\.hour) == [18, 8, 12])
        #expect(home.commuteStops?.map(\.hour) == [18, 8])
    }

    @Test("片方の欠測を隣の時刻で埋めず、保存済みと期限切れには通勤予報を出さない")
    @MainActor func partialData() throws {
        let now = at(6)
        let weather = sample(now, [row(7), row(8, chance: 102), row(18), row(20)])
        let pref = CommutePreferences(first: 7, second: 19, theme: .summer)
        let pair = try #require(OutingForecast(weather: weather, now: now, live: true, preferences: pref)?.commuteStops)
        #expect(pair[0].probability == nil)
        #expect(pair[1].date == at(19))
        #expect(pair[1].forecast == nil)
        func card(_ time: Date, live: Bool) -> CommuteWidgetView? {
            CommuteWidgetView(weather: weather, now: time, placeName: "QA", units: .fahrenheit,
                              live: live, preferences: pref)
        }
        #expect(card(now, live: true) != nil)
        #expect(card(now, live: false) == nil)
        #expect(card(at(7), live: true) == nil)
    }

    @Test("深夜の指定は日付変更と0時1分の両方で切り替わり、1時間で既存表示へ戻る")
    func midnight() throws {
        let now = at(23.75)
        let weather = sample(now, [row(24), row(31), row(48)])
        let pref = CommutePreferences(first: 7, second: 0)
        let minuteAfter = at(24).addingTimeInterval(60)
        #expect(OutingForecast.widgetTransitions(weather: weather, now: now, preferences: pref)
                == [at(24), minuteAfter, at(24.75)])
        func pair(at date: Date) throws -> [OutingForecast.Stop] {
            try #require(OutingForecast(weather: weather, now: date, live: true, preferences: pref)?.commuteStops)
        }
        let before = try pair(at: now)
        let midnight = try pair(at: at(24))
        let after = try pair(at: minuteAfter)
        #expect(before.map(\.tomorrow) == [true, true])
        #expect(midnight.map(\.tomorrow) == [false, false])
        #expect(after.map(\.date) == [at(31), at(48)])
        #expect(after.map(\.tomorrow) == [false, true])
    }

    @Test("夏時間開始日に存在しない2時を3時へずらさない")
    func daylightSavingGap() throws {
        let iso = ISO8601DateFormatter()
        let now = try #require(iso.date(from: "2026-03-08T01:30:00-05:00"))
        let next = try #require(iso.date(from: "2026-03-08T03:00:00-04:00"))
        let row = HourForecast(id: 0, date: next, temperature: 5, kind: .cloudy,
                               isDay: false, precipitationProbability: 50)
        let weather = sample(now, [row], zone: "America/New_York")
        let pref = CommutePreferences(first: 2, second: 3)
        let forecast = try #require(OutingForecast(weather: weather, now: now, live: true, preferences: pref))
        #expect(forecast.stops.map(\.date) == [next])
        #expect(forecast.commuteStops == nil)
        #expect(OutingForecast.widgetTransitions(weather: weather, now: now, preferences: pref)
                == [next.addingTimeInterval(60), now.addingTimeInterval(3600)])
    }

    @Test("夏時間の終了日は1時台の途中でも2回目の1時を翌日に飛ばさない")
    func repeatedHour() throws {
        let iso = ISO8601DateFormatter()
        let now = try #require(iso.date(from: "2026-11-01T01:30:00-04:00"))
        let next = try #require(iso.date(from: "2026-11-01T01:00:00-05:00"))
        let forecast = HourForecast(id: 0, date: next, temperature: 3, kind: .cloudy,
                                    isDay: false, precipitationProbability: 70)
        let weather = sample(now, [forecast], zone: "America/New_York")
        let pref = CommutePreferences(first: 1, second: 3)
        let stops = try #require(OutingForecast(weather: weather, now: now, live: true, preferences: pref)?.commuteStops)
        #expect(stops.first?.date == next)
        #expect(stops.first?.tomorrow == false)
        #expect(OutingForecast.widgetTransitions(weather: weather, now: now, preferences: pref)
                == [next.addingTimeInterval(60), now.addingTimeInterval(3600)])
    }
}
