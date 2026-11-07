import Testing
import Foundation
@testable import AuroraWeather

/// ロケールや選択単位によってだけ現れる、見落としやすいUI回帰を固定する。
struct AccessibilityRegressionTests {

    @Test("毎時予報は現在の時間を59分まで残し、次の時間で古いコマを外す")
    func hourlyDisplayKeepsCurrentHour() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 10)))
        let hours = (-1...1).enumerated().map { index, offset in
            HourForecast(id: index, date: start.addingTimeInterval(Double(offset) * 3600), temperature: 20, kind: .clear, isDay: true, precipitationProbability: nil)
        }
        for minute in [0, 29, 30, 31, 59] {
            let now = start.addingTimeInterval(Double(minute) * 60)
            let shown = HourlyForecastCard.hoursForDisplay(hours, now: now, calendar: calendar)
            #expect(shown.map(\.id) == [1, 2])
            #expect(HourlyForecastCard.currentHourIndex(in: shown, now: now, calendar: calendar) == 0)
        }
        let nextHour = start.addingTimeInterval(3600)
        #expect(HourlyForecastCard.hoursForDisplay(hours, now: nextHour, calendar: calendar).map(\.id) == [2])
    }

    @Test("気温グラフと時間別予報は同じ時間を表示する")
    func temperatureChartMatchesHourlyForecast() throws {
        for identifier in ["Asia/Tokyo", "Asia/Kathmandu", "America/New_York"] {
            let timeZone = try #require(TimeZone(identifier: identifier))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 10)))
            let hours = (-1...1).enumerated().map { index, offset in
                HourForecast(id: index, date: start.addingTimeInterval(Double(offset) * 3600), temperature: 20, kind: .clear, isDay: true, precipitationProbability: nil)
            }
            for minute in [0, 29, 30, 31, 59, 60] {
                let now = start.addingTimeInterval(Double(minute) * 60)
                let chart = TemperatureChartCard.hoursForDisplay(hours, now: now, timeZone: timeZone)
                let hourly = HourlyForecastCard.hoursForDisplay(hours, now: now, calendar: calendar)
                #expect(chart.map(\.id) == hourly.map(\.id))
                #expect(chart.map(\.id) == (minute == 60 ? [2] : [1, 2]))
            }
            #expect(TemperatureChartCard.hoursForDisplay([], now: start, timeZone: timeZone).isEmpty)
        }
    }

    @Test("日曜始まりの月表示は日曜列に1日を置く")
    func sundayFirstMonthLayout() throws {
        let calendar = Self.gregorianCalendar(firstWeekday: 1)
        let august2026 = try #require(calendar.date(from: DateComponents(year: 2026, month: 8, day: 1)))

        let days = OrbCalendarLayout.monthDays(for: august2026, calendar: calendar)

        #expect(days.firstIndex(where: { $0 != nil }) == 6)
        #expect(days.compactMap { $0 }.count == 31)
    }

    @Test("月曜始まりの月表示は月曜を先頭列として空欄を計算する")
    func mondayFirstMonthLayout() throws {
        let calendar = Self.gregorianCalendar(firstWeekday: 2)
        let august2026 = try #require(calendar.date(from: DateComponents(year: 2026, month: 8, day: 1)))

        let days = OrbCalendarLayout.monthDays(for: august2026, calendar: calendar)

        #expect(days.firstIndex(where: { $0 != nil }) == 5)
        #expect(days.compactMap { $0 }.count == 31)
    }

    @Test("毎時予報の現在読み上げは実際の現在時刻のコマに付く")
    func hourlyCurrentAccessibilityFollowsCurrentHourIndex() throws {
        let calendar = Self.gregorianCalendar(firstWeekday: 1)
        let now = try #require(calendar.date(from: DateComponents(
            year: 2026, month: 8, day: 26, hour: 10, minute: 30
        )))
        let hours = [-1, 0, 1].enumerated().map { pair in
            let (index, offset) = pair
            return HourForecast(
                id: index,
                date: now.addingTimeInterval(TimeInterval(offset * 3_600)),
                temperature: 20,
                kind: .clear,
                isDay: true,
                precipitationProbability: nil
            )
        }

        let currentIndex = HourlyForecastCard.currentHourIndex(
            in: hours,
            now: now,
            calendar: calendar
        )
        let labels = hours.indices.map { index in
            HourlyForecastCard.accessibilityTimeLabel(
                isCurrentHour: index == currentIndex,
                date: hours[index].date,
                timeZone: calendar.timeZone
            )
        }

        #expect(currentIndex == 1, "先頭が過去のキャッシュでも、現在時刻は2件目")
        #expect(labels[0] != String(localized: "現在"))
        #expect(labels[1] == String(localized: "現在"))
    }

    @Test("風速の読み上げは選択した単位系と一致する")
    func windAccessibilityUsesSelectedUnits() {
        let metric = WindCompassView.accessibilityText(
            direction: 0,
            speed: 5,
            units: .celsius
        )
        let imperial = WindCompassView.accessibilityText(
            direction: 0,
            speed: 5,
            units: .fahrenheit
        )

        #expect(metric.contains("5 m/s"))
        #expect(imperial.contains("11 mph"))
        #expect(!imperial.contains("m/s"))
    }

    @Test("天気ヘッダーは表示中だけ空玉の一言を読み上げる")
    func headerVoiceFollowsVisibleState() {
        let summary = "QA summary"
        let voice = "QA voice"
        let expanded = CurrentHeaderView.accessibilityLabel(summary: summary, voice: voice, collapseProgress: 0)
        let partlyExpanded = CurrentHeaderView.accessibilityLabel(summary: summary, voice: voice, collapseProgress: 0.5)
        #expect(expanded.contains(summary) && expanded.contains(voice))
        #expect(partlyExpanded.contains(voice))
        #expect(CurrentHeaderView.accessibilityLabel(summary: summary, voice: voice, collapseProgress: 0.625) == summary)
        #expect(CurrentHeaderView.accessibilityLabel(summary: summary, voice: voice, collapseProgress: 1) == summary)
    }

    @Test("レーダーの時刻スライダーは時刻と実況・予測を読み上げる")
    func radarSliderAccessibilityDescribesFrame() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let observedFrame = RadarFrame(
            baseTime: "20260826100000",
            validTime: "20260826100000",
            isForecast: false
        )
        let forecastFrame = RadarFrame(
            baseTime: "20260826100000",
            validTime: "20260826103000",
            isForecast: true
        )

        let observed = RadarSheet.accessibilityValue(for: observedFrame, timeZone: tokyo)
        let forecast = RadarSheet.accessibilityValue(for: forecastFrame, timeZone: tokyo)
        #expect(observed.contains(observedFrame.date.yearMonthDayLabel(in: tokyo)))
        #expect(forecast.contains(forecastFrame.date.yearMonthDayLabel(in: tokyo)))

        #expect(observed.contains(String(localized: "実況")))
        #expect(forecast.contains(String(localized: "予測")))
        #expect(observed.contains { $0.isNumber })
        #expect(forecast.contains { $0.isNumber })
        #expect(RadarSheet.accessibilityValue(for: nil, timeZone: tokyo).isEmpty)
    }

    @Test("レーダーの読み上げは地点の現地日付と年を含む")
    func radarAccessibilityIncludesLocalDateAcrossYears() throws {
        let frame = RadarFrame(baseTime: "20261231145500", validTime: "20261231150500", isForecast: true)
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let honolulu = try #require(TimeZone(identifier: "Pacific/Honolulu"))
        let tokyoValue = RadarSheet.accessibilityValue(for: frame, timeZone: tokyo)
        let honoluluValue = RadarSheet.accessibilityValue(for: frame, timeZone: honolulu)
        #expect(tokyoValue.contains(frame.date.yearMonthDayLabel(in: tokyo)))
        #expect(honoluluValue.contains(frame.date.yearMonthDayLabel(in: honolulu)))
        #expect(frame.date.yearMonthDayLabel(in: tokyo) != frame.date.yearMonthDayLabel(in: honolulu))
    }

    private static func gregorianCalendar(firstWeekday: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = firstWeekday
        return calendar
    }
}

/// 時間別予報の日付は、端末ではなく表示中の都市の日付で区切る。
@MainActor
struct HourlyDayContextTests {
    @Test("先頭と現地の午前0時だけに日付を添える")
    func firstColumnAndMidnightStartGroups() throws {
        for identifier in ["Asia/Tokyo", "Asia/Kathmandu"] {
            let zone = try #require(TimeZone(identifier: identifier))
            let hours = try Self.hours([
                Self.date(day: 5, hour: 22, zone: zone),
                Self.date(day: 5, hour: 23, zone: zone),
                Self.date(day: 6, hour: 0, zone: zone),
                Self.date(day: 6, hour: 1, zone: zone)
            ])
            #expect(hours.indices.map { HourlyForecastCard.startsNewDay(at: $0, in: hours, timeZone: zone) } == [true, false, true, false])
        }
    }

    @Test("予報に時間や日が抜けても表示先頭と次の日付を示す")
    func gapsAndFilteredFirstColumnKeepDateContext() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let hours = try Self.hours([
            Self.date(day: 5, hour: 22, zone: zone),
            Self.date(day: 7, hour: 3, zone: zone),
            Self.date(day: 7, hour: 12, zone: zone),
            Self.date(day: 8, hour: 11, zone: zone)
        ])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let now = try Self.date(day: 5, hour: 23, minute: 45, zone: zone)
        let shown = HourlyForecastCard.hoursForDisplay(hours, now: now, calendar: calendar)
        #expect(shown.map(\.id) == [1, 2, 3])
        #expect(shown.indices.map { HourlyForecastCard.startsNewDay(at: $0, in: shown, timeZone: zone) } == [true, false, true])
        #expect(HourlyForecastCard.currentHourIndex(in: shown, now: now, calendar: calendar) == nil)
    }

    @Test("同じ時刻の組でも都市の日付境界と夏時間の境界を区別する")
    func cityTimeZoneAndDSTChooseDayBoundaries() throws {
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        let hours = try Self.hours([
            Self.date(day: 5, hour: 14, zone: utc),
            Self.date(day: 5, hour: 15, zone: utc)
        ])
        #expect(HourlyForecastCard.startsNewDay(at: 1, in: hours, timeZone: tokyo))
        #expect(!HourlyForecastCard.startsNewDay(at: 1, in: hours, timeZone: newYork))

        // 夏時間終了で1時台が繰り返されても、同じ現地日付なら区切らない。
        let repeatedHour = try Self.hours([
            Self.date(day: 1, hour: 5, minute: 30, zone: utc),
            Self.date(day: 1, hour: 6, minute: 30, zone: utc)
        ])
        #expect(!HourlyForecastCard.startsNewDay(at: 1, in: repeatedHour, timeZone: newYork))
    }

    @Test("異なる日の同じ時刻は日付を含めて読み上げ現在の案内は保つ")
    func accessibilityDistinguishesDatesAndKeepsNow() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let first = try Self.date(day: 5, hour: 23, zone: zone)
        let next = try Self.date(day: 6, hour: 23, zone: zone)
        let firstLabel = HourlyForecastCard.accessibilityTimeLabel(isCurrentHour: false, date: first, timeZone: zone)
        let nextLabel = HourlyForecastCard.accessibilityTimeLabel(isCurrentHour: false, date: next, timeZone: zone)
        #expect(first.hourLabel(in: zone) == next.hourLabel(in: zone))
        #expect(firstLabel != nextLabel)
        #expect(firstLabel.contains(first.monthDayLabel(in: zone)))
        #expect(nextLabel.contains(next.monthDayLabel(in: zone)))
        #expect(firstLabel.contains(first.hourLabel(in: zone)))
        #expect(HourlyForecastCard.accessibilityTimeLabel(isCurrentHour: true, date: first, timeZone: zone) == String(localized: "現在"))
    }

    @Test("空配列と範囲外の位置には日付見出しを作らない")
    func invalidPositionsDoNotCreateGroups() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        #expect(!HourlyForecastCard.startsNewDay(at: 0, in: [], timeZone: zone))
        let hours = try Self.hours([Self.date(day: 5, hour: 12, zone: zone)])
        #expect(!HourlyForecastCard.startsNewDay(at: -1, in: hours, timeZone: zone))
        #expect(!HourlyForecastCard.startsNewDay(at: 1, in: hours, timeZone: zone))
        #expect(HourlyForecastCard.startsNewDay(at: 0, in: hours, timeZone: zone))
    }

    private static func date(day: Int, hour: Int, minute: Int = 0, zone: TimeZone) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute)))
    }

    private static func hours(_ dates: [Date]) -> [HourForecast] {
        dates.enumerated().map { index, date in
            HourForecast(id: index, date: date, temperature: 20, kind: .clear, isDay: true, precipitationProbability: nil)
        }
    }
}
