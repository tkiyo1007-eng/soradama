import Foundation
import Testing
@testable import AuroraWeather

struct OutingForecastTests {
    // 12月17日0時（日本時間）。端末の設定に依存しない。
    private let midnight = Date(timeIntervalSince1970: 1_797_433_200)
    private var tokyo: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return value
    }

    private func at(_ hour: Double) -> Date {
        tokyo.startOfDay(for: midnight).addingTimeInterval(hour * 3600)
    }

    private func sample(_ now: Date, hours: [HourForecast], wind: Double = 2, current: WeatherKind = .clear,
                        zone: String = "Asia/Tokyo") -> WeatherBundle {
        WeatherBundle(fetchedAt: now, timeZoneID: zone, temperature: 16, apparentTemperature: 16,
                      kind: current, isDay: true, humidity: 50, windSpeed: wind, windDirection: 45,
                      pressure: 1010, uvIndex: nil, visibility: nil, sunrise: now, sunset: now, hours: hours, days: [])
    }

    private func row(_ hour: Int, _ temp: Double = 15, _ kind: WeatherKind = .clear,
                     chance: Double? = 10, daylight: Bool = true) -> HourForecast {
        HourForecast(id: hour, date: at(Double(hour)), temperature: temp, kind: kind,
                     isDay: true, precipitationProbability: chance, daylightKnown: daylight)
    }

    @Test("地点の日付で切り替え、18時の降水確率は19時の値を使う")
    func localDate() throws {
        let now = at(8.1)
        let weather = sample(now, hours: [row(8), row(12), row(18, 9, .rain), row(19, chance: 80), row(32)])
        let outlook = try #require(OutingForecast(weather: weather, now: now, live: true))
        #expect(outlook.stops.map(\.hour) == [12, 18, 8])
        #expect(outlook.stops.map(\.tomorrow) == [false, false, true])
        #expect(outlook.stops[1].probability == 80)
        #expect(outlook.stops[2].date == at(32))
        #expect(outlook.stops[2].probability == nil)
        #expect(outlook.change(from: 16, units: .celsius)?.contains("7°") == true)
        #expect(outlook.change(from: 16, units: .fahrenheit)?.contains("13°") == true)
        #expect(OutingForecast(weather: weather, now: now, live: false) == nil)
        #expect(OutingForecast(weather: weather, now: at(9.1), live: true) == nil)
    }

    @Test("深夜の案内は翌日の朝を基準とし、翌日の日付を取り違えない")
    func overnight() throws {
        let now = at(22)
        let weather = sample(now, hours: [row(32, 9), row(36, 20), row(42, 10)])
        let plan = try #require(OutingForecast(weather: weather, now: now, live: true))
        #expect(plan.stops.allSatisfy { $0.tomorrow })
        #expect(plan.change(from: 3, units: .celsius)?.contains("11°") == true)
        let exact = sample(at(8), hours: [row(8), row(32)])
        #expect(OutingForecast(weather: exact, now: at(8), live: true)?.stops.first?.date == at(8))
        #expect(OutingForecast(weather: exact, now: at(8).addingTimeInterval(60), live: true)?.stops.last?.date == at(32))
    }

    @Test("夏時間終了日でも現地の朝8時を選ぶ")
    func dst() throws {
        let formatter = ISO8601DateFormatter()
        let date = try #require(formatter.date(from: "2026-10-31T22:00:00-04:00"))
        let next = try #require(formatter.date(from: "2026-11-01T08:00:00-05:00"))
        let hour = HourForecast(id: 1, date: next, temperature: 10, kind: .clear, isDay: true, precipitationProbability: 0)
        let weather = sample(date, hours: [hour], zone: "America/New_York")
        let plan = try #require(OutingForecast(weather: weather, now: date, live: true))
        #expect(plan.stops.first?.forecast?.date == next)
    }

    @Test("重複・昼夜不明・非数値・未確認の地点から予報を作らない")
    func missingValues() throws {
        let now = at(7)
        let bad = [row(8), row(8), row(12, daylight: false), row(18, .nan)]
        #expect(OutingForecast(weather: sample(now, hours: bad), now: now, live: true) == nil)
        let weather = sample(now, hours: [row(8), row(9, chance: 100), row(9, chance: 0), row(12), row(13, chance: 0)])
        let outlook = try #require(OutingForecast(weather: weather, now: now, live: true))
        #expect(outlook.stops[0].probability == nil)
        #expect(outlook.stops[1].probability == 0)
        #expect(outlook.stops[2].forecast == nil)
        #expect(outlook.change(from: 16, units: .celsius) == nil)
    }

    @MainActor @Test("明日の同じ時刻に移動するときだけ通常の24列を延ばす")
    func jumpBeyond24() throws {
        let now = at(8.2)
        var weather = sample(now, hours: (8...32).map { row($0) })
        weather.additionalMorningHours = [row(33, chance: 72)]
        let outlook = try #require(OutingForecast(weather: weather, now: now, live: true))
        #expect(outlook.stops.last?.probability == 72)
        let hours = weather.hours + weather.additionalMorningHours
        var card = HourlyForecastCard(weather: weather, degrees: { _ in "" }, now: now)
        #expect(card.visibleColumns(hours: hours, calendar: tokyo).count == 24)
        card.focusRequest = .init(date: at(32), isOuting: true)
        #expect(card.visibleColumns(hours: hours, calendar: tokyo).last?.date == at(32))
    }

    @Test("夜は今夜の雨を優先し、晴れていれば翌日の靴と上着の目安を出す")
    func eveningPreparation() {
        let now = at(22)
        func tip(_ kind: WeatherKind, tonight: Double = 10) -> String? {
            var hours = (22...41).map { row($0, $0 == 32 ? 9 : 16, chance: $0 == 23 ? tonight : 10) }
            hours.append(row(42, 10, kind))
            let weather = sample(now, hours: hours)
            return OrbVoice.outingTip(for: weather, rain: UmbrellaForecast(weather: weather, now: now))
        }
        let evening = String(localized: "明日の帰り")
        #expect(tip(.rain) == String(localized: "\(evening)は雨。濡れにくい靴で。"))
        #expect(tip(.snow) == String(localized: "\(evening)は雪。滑りにくい靴で。"))
        #expect(tip(.clear) == String(localized: "明日は朝と昼で気温差。脱ぎやすい上着を。"))
        #expect(tip(.rain, tonight: 90) == nil)
    }

    @Test("雨、雪、気温差、風に合わせた一言を選ぶ")
    func clothes() {
        let now = at(9)
        func line(_ kind: WeatherKind, wind: Double = 2, evening: Double = 16) -> String? {
            let hours = (9...20).map { $0 == 18 ? row($0, evening, kind) : row($0) }
            let weather = sample(now, hours: hours, wind: wind)
            return OrbVoice.outingTip(for: weather, rain: UmbrellaForecast(weather: weather, now: now))
        }
        #expect(line(.rain) == String(localized: "帰りは雨の予報。濡れにくい靴で。"))
        #expect(line(.snow) == String(localized: "帰りは雪の予報。滑りにくい靴で。"))
        #expect(line(.clear, wind: 8) == String(localized: "風が強め。風を通しにくい上着を。"))
        #expect(line(.clear, evening: 9) == String(localized: "帰りは冷えそう。上着を一枚。"))
    }

    @Test("7時は天気、19時は降水確率だけを含め、低確率でも雪の予報を優先する")
    func morningSnow() throws {
        let now = at(6)
        let hours = (7...19).map { row($0, 2, $0 == 7 ? .snow : $0 == 19 ? .rain : .clear, chance: $0 == 7 ? 90 : 10) }
        let weather = sample(now, hours: hours)
        let forecast = try #require(NotificationService.morningForecast(for: weather, now: now, calendar: tokyo))
        #expect(forecast.firstSnow == at(7) && forecast.firstRain == nil)
        #expect(forecast.probability == 10)
        #expect(forecast.message(place: "QA", calendar: tokyo).title == String(localized: "雪の予報です"))
        #expect(NotificationService.canScheduleMorning(weather, now: now))
        #expect(!NotificationService.canScheduleMorning(weather, now: at(7)))
        #expect(!NotificationService.canScheduleMorning(weather, now: at(3)))
    }

    @Test("雨と雪の時間を最大確率の時間と混同しない")
    func morningMixed() throws {
        let now = at(6)
        let hours = (7...19).map { row($0, 4, $0 == 12 ? .rain : $0 == 17 ? .snow : .clear, chance: $0 == 19 ? 80 : 10) }
        let forecast = try #require(NotificationService.morningForecast(for: sample(now, hours: hours), now: now, calendar: tokyo))
        #expect(forecast.firstRain == at(12) && forecast.firstSnow == at(17))
        #expect(forecast.peak.firstInterval.start == at(18))
        let message = forecast.message(place: "QA", calendar: tokyo)
        #expect(message.body.contains("QA") && message.body.contains("80%"))
        #expect(message.title == String(localized: "雨と雪の予報です"))
    }
}
