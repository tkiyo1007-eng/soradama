import Foundation
import Testing
@testable import AuroraWeather

struct OrbDayComparisonTests {
    private func orb(_ key: String, place: String = "上越市", kind: WeatherKind = .rain) -> DailyOrb {
        DailyOrb(dateKey: key, kind: kind, tempMax: 15, tempMin: 6, humidity: 75,
                 precipProbability: nil, placeName: place, isMilestone: kind == .thunderstorm,
                 timeOfDay: kind == .thunderstorm ? .night : .dusk)
    }

    @Test("端末の年越しで前月末と元日を並べ、地点や記録時の空、降水確率の欠測をそのまま保つ")
    func newYear() throws {
        var calendar = Calendar(identifier: .japanese)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let midnight = try #require(ISO8601DateFormatter().date(from: "2026-12-31T15:00:00Z"))
        let previous = orb("2026-12-31")
        let today = orb("2027-01-01", place: "金沢市", kind: .thunderstorm)
        let records = [previous.dateKey: previous, today.dateKey: today]
        let pair = try #require(OrbCalendarLayout.recentPair(
            for: midnight, now: midnight, calendar: calendar, orbs: records
        ))
        #expect(pair.yesterday == previous)
        #expect(pair.today == today)
        #expect(OrbCalendarLayout.recentPair(
            for: midnight.addingTimeInterval(-1), now: midnight, calendar: calendar, orbs: records
        ) == nil)
    }

    @Test("今月以外には表示せず、今月はカレンダーで選んだ日にかかわらず昨日と今日を使う")
    func displayedMonth() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-19T13:00:00Z"))
        let previous = orb("2026-12-18")
        let today = orb("2026-12-19")
        let records = [previous.dateKey: previous, today.dateKey: today]
        for offset in [-12, -1, 0, 1] {
            let date = try #require(calendar.date(byAdding: .month, value: offset, to: now))
            let month = try #require(calendar.dateInterval(of: .month, for: date))
            let pair = OrbCalendarLayout.recentPair(for: month.start, now: now, calendar: calendar, orbs: records)
            #expect((pair != nil) == (offset == 0))
        }
    }

    @Test("片方の記録がない日や保存キーが違う日は、直近の空玉や翌日の記録で補わない")
    func missingOrMismatchedDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-19T21:00:00Z"))
        let older = orb("2026-12-17")
        let previous = orb("2026-12-18")
        let today = orb("2026-12-19")
        let next = orb("2026-12-20")
        for records in [
            [older.dateKey: older, today.dateKey: today],
            [previous.dateKey: previous, next.dateKey: next],
            [previous.dateKey: older, today.dateKey: today],
            [previous.dateKey: previous, today.dateKey: next]
        ] {
            #expect(OrbCalendarLayout.recentPair(for: now, now: now, calendar: calendar, orbs: records) == nil)
        }
    }

    @Test("夏時間の境界でも24時間前ではなく端末の暦の前日を選ぶ")
    func daylightSavingTransitions() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        for (instant, yesterday, today) in [
            ("2026-03-09T04:01:00Z", "2026-03-08", "2026-03-09"),
            ("2026-11-02T04:59:00Z", "2026-10-31", "2026-11-01")
        ] {
            let now = try #require(ISO8601DateFormatter().date(from: instant))
            let pair = try #require(OrbCalendarLayout.recentPair(
                for: now, now: now, calendar: calendar, orbs: [yesterday: orb(yesterday), today: orb(today)]
            ))
            #expect(pair.yesterday.dateKey == yesterday)
            #expect(pair.today.dateKey == today)
        }
    }
}
