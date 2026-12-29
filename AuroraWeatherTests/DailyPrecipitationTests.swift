import Foundation
import Testing
@testable import AuroraWeather

struct DailyPrecipitationTests {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    private let midnight = ISO8601DateFormatter().date(from: "2026-12-29T00:00:00+09:00")!

    // Test inputs are indexed by the start of the hour, like the hourly card.
    private func forecast(start: Date? = nil, count: Int = 24,
                          amount: (Int) -> Double? = { _ in 1 },
                          chance: (Int) -> Double? = { _ in 30 },
                          kind: (Int) -> WeatherKind? = { _ in .rain }) -> DayForecast {
        let date = start ?? midnight
        let hours = (0..<count).map { i in
            PrecipitationHour(end: date.addingTimeInterval(Double(i + 1) * 3600),
                              probability: chance(i), millimeters: amount(i), kind: kind(i))
        }
        return DayForecast(id: 9, date: date, kind: .rain, tempMax: 8, tempMin: 6,
                           precipitationProbability: 100, precipitationHours: hours)
    }

    @Test("19時32分は19時台の全量を含み、20時ちょうどに切り替わる")
    func currentHourBoundary() throws {
        let day = forecast(amount: { [7: 10.0, 19: 2, 20: 1, 23: 0.5][$0] ?? 0 })
        let now = midnight.addingTimeInterval(19 * 3600 + 32 * 60)
        let current = try #require(DailyPrecipitation(day: day, now: now, timeZone: tokyo))
        #expect(current.total == 13.5)
        #expect(current.summaryAmount == 3.5)
        #expect(current.coverage == String(localized: "\(19)時以降"))
        #expect(current.periods.filter(\.isCurrent).map(\.id) == [6])
        #expect(current.periods[2].millimeters == 10)
        let next = try #require(DailyPrecipitation(day: day, now: midnight.addingTimeInterval(20 * 3600), timeZone: tokyo))
        #expect(next.summaryAmount == 1.5)
        #expect(next.total == current.total)
    }

    @Test("過去の欠測で残りの時間まで欠測にせず、日付をまたいだら昨日を除く")
    func earlierGapAndRollover() throws {
        let day = forecast(amount: { $0 == 7 ? nil : 0 })
        let now = midnight.addingTimeInterval(23 * 3600)
        let result = try #require(DailyPrecipitation(day: day, now: now, timeZone: tokyo))
        #expect(result.total == nil)
        #expect(result.summaryAmount == 0)
        #expect(DailyPrecipitation(day: day, now: now.addingTimeInterval(3600), timeZone: tokyo) == nil)
    }

    @Test("表示順によらず現地の暦日で明後日まで朝の予報、3日先からは傾向を示す")
    func localDayDistance() throws {
        let day = forecast(amount: { (6..<9).contains($0) ? 1 : 0 })
        let near = try #require(DailyPrecipitation(day: day, now: midnight.addingTimeInterval(-86401), timeZone: tokyo))
        let far = try #require(DailyPrecipitation(day: day, now: midnight.addingTimeInterval(-172801), timeZone: tokyo))
        #expect(near.daysAhead == 2)
        #expect(far.daysAhead == 3)
        let morning = String(localized: "朝")
        #expect(near.summary == String(localized: "\(morning)に\(WeatherKind.rain.label.lowercased())"))
        #expect(far.summary == String(localized: "一時\(WeatherKind.rain.label.lowercased())"))
        #expect(near.summaryAmount == 3)
        #expect(far.summaryAmount == near.summaryAmount)
    }

    @Test("夕方から日付が変わるまで続く雨。翌0時終端を含める")
    func eveningToMidnight() throws {
        let day = forecast(amount: { $0 >= 16 ? 1.5 : 0 })
        let result = try #require(DailyPrecipitation(day: day, now: midnight.addingTimeInterval(-60), timeZone: tokyo))
        let evening = String(localized: "夕方")
        #expect(result.summary == String(localized: "\(evening.lowercased())から\(WeatherKind.rain.label)"))
        #expect(result.summaryAmount == 12)
        #expect(result.periods.last?.millimeters == 4.5)
    }

    @Test("雪だけの朝と、雨と雪が混じる朝を区別する")
    func mixedPrecipitation() throws {
        let morning = String(localized: "朝")
        for mixed in [true, false] {
            let day = forecast(amount: { (6..<8).contains($0) ? 1 : 0 }, kind: { mixed && $0 == 7 ? .rain : .snow })
            let result = try #require(DailyPrecipitation(day: day, now: midnight, timeZone: tokyo))
            let phase = mixed ? String(localized: "降水") : WeatherKind.snow.label
            #expect(result.summary == String(localized: "\(morning)に\(phase.lowercased())"))
            #expect(result.summaryAmount == 2)
        }
    }

    @Test("各帯の確率は最大、量は合計。不正な量と欠測の確率は独立に扱う")
    func independentMetrics() throws {
        let day = forecast(amount: { $0 == 5 ? -1 : 0.5 },
                           chance: { $0 == 6 ? nil : ($0 == 4 ? 87 : 20) })
        let result = try #require(DailyPrecipitation(day: day, now: midnight, timeZone: tokyo))
        #expect(result.periods[1].probability == 87)
        #expect(result.periods[1].millimeters == nil)
        #expect(result.periods[2].probability == nil)
        #expect(result.periods[2].millimeters == 1.5)
        #expect(result.total == nil)
        #expect(result.summaryAmount == nil)
    }

    @Test("途中で抜けた時刻と重複した時刻を補完しない")
    func ambiguousHours() throws {
        var day = forecast()
        var hours = try #require(day.precipitationHours)
        hours.remove(at: 12)
        hours.append(hours[3])
        day.precipitationHours = hours.reversed()
        let result = try #require(DailyPrecipitation(day: day, now: midnight, timeZone: tokyo))
        #expect(result.summaryAmount == nil)
        #expect(result.periods.filter { $0.millimeters == nil }.map(\.id) == [1, 4])
        #expect(result.periods.filter { $0.probability == nil }.map(\.id) == [1, 4])
    }

    @Test("最終日は23時までの量と範囲を明記し、一日の合計には使わない")
    func incompleteFinalDay() throws {
        let day = forecast(count: 23)
        let result = try #require(DailyPrecipitation(day: day, now: midnight.addingTimeInterval(-9 * 86400), timeZone: tokyo))
        #expect(result.total == nil)
        #expect(result.summaryAmount == 23)
        #expect(result.coverage == String(localized: "\(0)〜\(23)時"))
        #expect(result.periods.last?.millimeters == nil)
        #expect(result.periods.last?.probability == nil)
    }

    @Test("夏時間の開始日は未明が2時間、終了日は4時間。合計は実際の経過時間に合わせる")
    func daylightSavingTime() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        for (iso, count) in [("2026-03-08T05:00:00Z", 23), ("2026-11-01T04:00:00Z", 25)] {
            let start = try #require(ISO8601DateFormatter().date(from: iso))
            let day = forecast(start: start, count: count)
            let result = try #require(DailyPrecipitation(day: day, now: start, timeZone: zone))
            #expect(result.total == Double(count))
            #expect(result.periods[0].millimeters == Double(count - 21))
            #expect(result.periods.dropFirst().allSatisfy { $0.millimeters == 3 })
        }
    }

    @Test("旧キャッシュや全時間欠測から時間帯や量を作らない")
    func unavailable() {
        var day = forecast(amount: { _ in nil }, chance: { _ in nil })
        #expect(DailyPrecipitation(day: day, now: midnight, timeZone: tokyo) == nil)
        day.precipitationHours = nil
        #expect(DailyPrecipitation(day: day, now: midnight, timeZone: tokyo) == nil)
    }
}
