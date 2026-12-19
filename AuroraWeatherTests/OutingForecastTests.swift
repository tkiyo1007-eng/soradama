import Foundation
import Testing
import UserNotifications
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

    @Test("ウィジェットは今日の帰りと明日の朝を現地時刻順に並べ、直後1時間の確率を使う")
    func widgetCommute() throws {
        let now = at(11)
        var weather = sample(now, hours: [row(12), row(18, 6, .rain), row(19, chance: 80), row(32, 3)])
        weather.additionalMorningHours = [row(33, chance: 0)]
        let pair = try #require(OutingForecast(weather: weather, now: now, live: true)?.commuteStops)
        #expect(pair.map(\.date) == [at(18), at(32)])
        #expect(pair.map(\.tomorrow) == [false, true])
        #expect(pair.map(\.probability) == [80, 0])
        #expect(pair.map { $0.forecast?.temperature } == [6, 3])
    }

    @MainActor @Test("保存済み・古い予報・昼のみなら従来表示、片方の欠測は補わない")
    func widgetAvailability() throws {
        let now = at(7)
        let weather = sample(now, hours: [row(8), row(9, chance: 101), row(12), row(18, daylight: false)])
        let pair = try #require(OutingForecast(weather: weather, now: now, live: true)?.commuteStops)
        #expect(pair.first?.probability == nil)
        #expect(pair.last?.forecast == nil)
        #expect(CommuteWidgetView(weather: weather, now: now, placeName: "QA", units: .fahrenheit, live: true) != nil)
        #expect(CommuteWidgetView(weather: weather, now: now, placeName: "QA", units: .celsius, live: false) == nil)
        #expect(CommuteWidgetView(weather: weather, now: at(8), placeName: "QA", units: .celsius, live: true) == nil)
        let noon = sample(now, hours: [row(12)])
        #expect(OutingForecast(weather: noon, now: now, live: true)?.commuteStops == nil)
    }

    @Test("端末の再取得がなくても、地点の0時、8時1分、18時1分と鮮度切れに表示を切り替える")
    func widgetTransitions() throws {
        for (clock, boundary) in [(7.75, at(8).addingTimeInterval(60)),
                                  (17.75, at(18).addingTimeInterval(60)), (23.75, at(24))] {
            let now = at(clock)
            let weather = sample(now, hours: [row(8), row(18), row(32), row(42)])
            let expiry = now.addingTimeInterval(3600)
            #expect(OutingForecast.widgetTransitions(weather: weather, now: now) == [boundary, expiry])
            #expect(OutingForecast.widgetTransitions(weather: weather, now: boundary) == [expiry])
            #expect(OutingForecast.widgetTransitions(weather: weather, now: expiry).isEmpty)
            let before = try #require(OutingForecast(weather: weather, now: now, live: true)?.commuteStops)
            let after = try #require(OutingForecast(weather: weather, now: boundary, live: true)?.commuteStops)
            #expect(before.map(\.tomorrow) != after.map(\.tomorrow))
        }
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
        #expect(forecast.message(place: "QA", calendar: tokyo, units: .celsius).title == String(localized: "雪の予報です"))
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
        let message = forecast.message(place: "QA", calendar: tokyo, units: .celsius)
        #expect(message.body.contains("QA") && message.body.contains("80%"))
        #expect(message.title == String(localized: "雨と雪の予報です"))
    }

    @Test("翌朝の通知は予約日の8時・18時を使い、端末の設定に合わせた単位を明示する")
    func morningTemperatures() throws {
        let now = at(13)
        var weather = sample(now, hours: [row(18, 22)] + (31...37).map { row($0, $0 == 32 ? -2 : 12) })
        weather.additionalMorningHours = (38...43).map { row($0, $0 == 42 ? 7 : 11) }
        let forecast = try #require(NotificationService.morningForecast(for: weather, now: now, calendar: tokyo))
        #expect(forecast.fireDate == at(31))
        let metric = forecast.message(place: "QA", calendar: tokyo, units: .celsius).body
        let imperial = forecast.message(place: "QA", calendar: tokyo, units: .fahrenheit).body
        #expect(metric.contains("-2°C") && metric.contains("7°C"))
        #expect(imperial.contains("28°F") && imperial.contains("45°F"))
    }

    @Test("地点と端末に時差がある場合や温度の欠測時にも元の傘予報は残す")
    func morningTemperatureFallback() throws {
        let now = at(6)
        let hours = (7...19).map { row($0, chance: 60) }
        for weather in [sample(now, hours: hours, zone: "America/New_York"),
                        sample(now, hours: hours.filter { $0.date != at(18) } + [row(18, .nan)])] {
            let forecast = try #require(NotificationService.morningForecast(for: weather, now: now, calendar: tokyo))
            let message = forecast.message(place: "QA", calendar: tokyo, units: .celsius)
            #expect(message.body.contains("60%"))
            #expect(!message.body.contains("°"))
            #expect(forecast.fireDate == at(7))
        }
    }

    @Test("前夜に単位を変えても朝の雨の案内と予約時刻を維持し、違う地点・古い予報なら差し替えない")
    func pendingMorningUnits() throws {
        let now = at(22)
        let weather = sample(now, hours: (31...43).map { row($0, 10, $0 == 38 ? .rain : .clear, chance: 70) })
        let forecast = try #require(NotificationService.morningForecast(for: weather, now: now, calendar: tokyo))
        let before = forecast.message(place: "QA", calendar: tokyo, units: .celsius)
        let content = UNMutableNotificationContent()
        content.title = before.title
        content.body = before.body
        let components = tokyo.dateComponents([.year, .month, .day, .hour, .minute], from: forecast.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: NotificationService.morningAlertID, content: content, trigger: trigger)
        func replace(_ name: String, at date: Date) -> UNNotificationRequest? {
            NotificationService.replacingMorningUnits(in: request, weather: weather, placeName: name,
                                                       units: .fahrenheit, now: date, calendar: tokyo)
        }
        let updated = try #require(replace("QA", at: now))
        #expect(updated.identifier == request.identifier)
        #expect((updated.trigger as? UNCalendarNotificationTrigger)?.dateComponents == components)
        #expect(updated.content.title == before.title)
        #expect(updated.content.body == before.body.replacingOccurrences(of: "10°C", with: "50°F"))
        #expect(request.content.body == before.body)
        #expect(replace("Other", at: now) == nil)
        #expect(replace("QA", at: at(23)) == nil)
    }
}
