import Foundation
import Testing
@testable import AuroraWeather

@MainActor
struct RainTimingTests {
    private let hour = Date(timeIntervalSince1970: 1_800_021_600) // 23:00 JST
    private var now: Date { hour.addingTimeInterval(1500) }

    private func forecast(_ current: WeatherKind, _ sequence: [WeatherKind], missing: Int? = nil,
                          duplicate: Int? = nil, hidden: Int? = nil, probability: Double? = 10,
                          amounts: [Int: Double] = [:], start: Date? = nil, zone: String = "Asia/Tokyo") -> WeatherBundle {
        let base = start ?? hour
        var hours = [HourForecast]()
        for i in 0...12 where i != missing {
            let kind = i == 0 ? current : (i <= sequence.count ? sequence[i - 1] : sequence.last ?? current)
            let value = HourForecast(id: i, date: base.addingTimeInterval(Double(i) * 3600),
                                     temperature: 15, kind: kind, isDay: false,
                                     precipitationProbability: i == 4 && probability == 10 ? 80 : probability,
                                     daylightKnown: i != hidden, precipitationMM: amounts[i])
            hours.append(value)
            if i == duplicate { hours.append(value) }
        }
        return WeatherBundle(fetchedAt: base.addingTimeInterval(900), timeZoneID: zone, temperature: 15,
                             apparentTemperature: 14, kind: current, isDay: false, humidity: 80, windSpeed: 2,
                             windDirection: 0, pressure: 1010, uvIndex: nil, visibility: nil,
                             sunrise: base, sunset: base, hours: hours.reversed(), days: [])
    }

    @Test("雨の開始は確率のピークより先。日付をまたいだら最初の時刻に明日を付ける")
    func onsetAndBreak() throws {
        let weather = forecast(.clear, [.cloudy, .drizzle, .rain, .rain, .cloudy, .fog, .rain])
        let rain = UmbrellaForecast(weather: weather, now: now)
        let timing = try #require(rain.rainTiming)
        #expect(rain.linkedHour(in: weather) == hour.addingTimeInterval(2 * 3600))
        #expect(rain.peak?.firstInterval.start == hour.addingTimeInterval(3 * 3600))
        let text = timing.text(now: now, weather: weather, locale: Locale(identifier: "ja_JP"))
        #expect(text.title == "明日1時ごろから雨")
        #expect(text.detail == "4時ごろにやみ、6時ごろから再び雨")
        #expect(UmbrellaForecast(weather: weather, now: now, live: false).rainTiming == nil)
        #expect(UmbrellaForecast(weather: weather, now: hour.addingTimeInterval(7200)).rainTiming == nil)
    }

    @Test("降水確率がなくても天気の切り替わりは表示し、止み際へ移動できる")
    func stoppingAndReturning() throws {
        let weather = forecast(.rain, [.drizzle, .cloudy, .fog, .rain], probability: nil)
        let rain = UmbrellaForecast(weather: weather, now: now)
        let timing = try #require(rain.rainTiming)
        #expect(rain.peak == nil)
        #expect(rain.linkedHour(in: weather) == hour.addingTimeInterval(7200))
        let message = QuickRainSummary(weather: weather, forecast: rain).message(locale: Locale(identifier: "ja_JP"))
        #expect(message.label.contains("明日1時ごろにやむ見込み"))
        #expect(message.label.contains("3時ごろから再び雨"))
        #expect(message.chance.contains("不明"))
        #expect(timing.returnAfterBreak == nil)
    }

    @Test("欠測・重複・非表示・雪の先は推定しない。既に分かる開始だけは残す")
    func interrupted() {
        let kinds: [WeatherKind] = [.cloudy, .rain, .cloudy]
        for weather in [forecast(.clear, kinds, missing: 1), forecast(.clear, kinds, duplicate: 2),
                        forecast(.clear, kinds, hidden: 1), forecast(.rain, [.snow, .clear]),
                        forecast(.snow, [.clear, .rain]), forecast(.clear, [.clear]),
                        forecast(.rain, [.rain, .drizzle, .thunderstorm]),
                        forecast(.clear, Array(repeating: .clear, count: 10) + [.rain])] {
            #expect(UmbrellaForecast(weather: weather, now: now).rainTiming == nil)
        }
        for weather in [forecast(.clear, kinds, missing: 3), forecast(.clear, [.clear, .rain, .snow, .clear])] {
            let timing = UmbrellaForecast(weather: weather, now: now).rainTiming
            #expect(timing?.first == hour.addingTimeInterval(7200))
            #expect(timing?.second == nil)
        }
    }

    @Test("降水確率が低くても雨予報と傘不要を併記しない")
    func lowChance() {
        let weather = forecast(.clear, [.rain], probability: 0)
        let rain = UmbrellaForecast(weather: weather, now: now)
        #expect(rain.rainTiming != nil)
        #expect(!rain.index.accessibilityText.contains(String(localized: "不要でしょう")))
        #expect(rain.linkedHour(in: weather) == hour.addingTimeInterval(3600))
    }

    @Test("夏時間の終了で重なる時刻をUTCオフセットで区別")
    func repeatedTime() throws {
        let base = try #require(ISO8601DateFormatter().date(from: "2026-11-01T04:00:00Z"))
        let weather = forecast(.clear, [.rain, .clear], start: base, zone: "America/New_York")
        let timing = try #require(UmbrellaForecast(weather: weather, now: base).rainTiming)
        let text = timing.text(now: base, weather: weather, locale: Locale(identifier: "en_US"))
        #expect(text.title.contains("UTC-4"))
        #expect(text.detail?.contains("UTC-5") == true)
    }

    @Test("変わり目の列にだけ目印を付け、ホームと開始・終了・再降雨をそろえる")
    func hourlyMarkers() throws {
        let weather = forecast(.clear, [.cloudy, .drizzle, .rain, .thunderstorm, .cloudy, .fog, .rain, .clear],
                               probability: nil)
        let home = try #require(UmbrellaForecast(weather: weather, now: now).rainTiming)
        let card = HourlyForecastCard(weather: weather, degrees: { _ in "" }, now: now)
        let last = hour.addingTimeInterval(12 * 3600)
        let markers = card.rainMarkers(through: last)
        #expect(markers.count == 4)
        #expect(markers[home.first] == .starts)
        let end = try #require(home.second)
        let again = try #require(home.returnAfterBreak)
        #expect(markers[end] == .stops)
        #expect(markers[again] == .returns)
        #expect(markers[hour.addingTimeInterval(8 * 3600)] == .stops)
        #expect(card.rainMarkers(through: end).count == 2)
        #expect(card.rainMarkers(through: nil).isEmpty)
    }

    @Test("10時間より先も案内する。雨の最中なら次はやみ際、次の降り始めは再び雨")
    func laterRainAndWetStart() {
        let weather = forecast(.rain, [.drizzle, .cloudy] + Array(repeating: .clear, count: 8) + [.rain, .clear])
        let last = hour.addingTimeInterval(12 * 3600)
        let card = HourlyForecastCard(weather: weather, degrees: { _ in "" }, now: now)
        let markers = card.rainMarkers(through: last)
        #expect(markers.count == 3)
        #expect(markers[hour.addingTimeInterval(2 * 3600)] == .stops)
        #expect(markers[hour.addingTimeInterval(11 * 3600)] == .returns)
        #expect(markers[last] == .stops)
        #expect(UmbrellaForecast(weather: weather, now: now).rainTiming?.second == nil)
    }

    @Test("変化なし・保存済み・欠測・雪では、やみ際や降り始めを補わない")
    func suppressMarkers() {
        let last = hour.addingTimeInterval(12 * 3600)
        let kinds: [WeatherKind] = [.cloudy, .rain, .clear]
        for weather in [forecast(.clear, [.cloudy]), forecast(.rain, [.drizzle]),
                        forecast(.clear, kinds, missing: 1), forecast(.clear, kinds, duplicate: 1),
                        forecast(.clear, kinds, hidden: 1), forecast(.rain, [.snow, .clear])] {
            let card = HourlyForecastCard(weather: weather, degrees: { _ in "" }, now: now)
            #expect(card.rainMarkers(through: last).isEmpty)
        }
        let cached = HourlyForecastCard(weather: forecast(.clear, kinds), degrees: { _ in "" }, now: now, live: false)
        #expect(cached.rainMarkers(through: last).isEmpty)
    }

    @Test("降水量は区間の末尾で受け取り、表示は開始時刻。日付・欠測・保存済み・雪を区別")
    func rainStrengthAndAmount() throws {
        let kinds: [WeatherKind] = [.rain, .rain, .cloudy]
        let amounts: [Int: Double] = [1: 0, 2: 1.5, 3: 21]
        let weather = forecast(.clear, kinds, probability: nil, amounts: amounts)
        let values = HourForecast.amountsByStart(weather.hours)
        #expect(values[hour] == 0)
        #expect(values[hour.addingTimeInterval(3600)] == 1.5)
        #expect(values[hour.addingTimeInterval(10800)] == nil)
        let peak = try #require(UmbrellaForecast(weather: weather, now: now).strength)
        #expect(peak.start == hour.addingTimeInterval(7200))
        #expect(peak.millimeters == 21)
        let ja = Locale(identifier: "ja_JP")
        #expect(RainTiming.clock(peak.start, after: now, weather: weather, locale: ja) == "明日1時")
        #expect(UmbrellaForecast(weather: weather, now: now, live: false).strength == nil)
        let later = now.addingTimeInterval(3600)
        #expect(UmbrellaForecast(weather: weather, now: later).strength == nil)
        for incomplete in [forecast(.clear, kinds, missing: 2, amounts: amounts),
                           forecast(.clear, kinds, duplicate: 2, amounts: amounts),
                           forecast(.clear, kinds, hidden: 2, amounts: amounts),
                           forecast(.clear, [.rain, .snow, .rain], amounts: amounts),
                           forecast(.clear, kinds, amounts: [2: -1, 3: .nan]),
                           forecast(.clear, kinds)] {
            #expect(UmbrellaForecast(weather: incomplete, now: now).strength == nil)
        }
    }

    @Test("雨の階級の境界と微量・未取得・旧キャッシュを区別")
    func amountLabels() throws {
        let ja = Locale(identifier: "ja_JP")
        #expect(RainStrength.amountText(nil, locale: ja) == "—")
        #expect(RainStrength.amountText(0, locale: ja) == "0 mm")
        #expect(RainStrength.amountText(0.01, locale: ja) == "<0.1 mm")
        for (mm, label) in [(2.9, String(localized: "弱い雨")), (3, String(localized: "雨")),
                            (10, String(localized: "やや強い雨")), (20, String(localized: "強い雨")),
                            (30, String(localized: "激しい雨")), (50, String(localized: "非常に激しい雨")),
                            (80, String(localized: "猛烈な雨"))] {
            #expect(RainStrength(start: hour, millimeters: mm).label == label)
        }
        let data = Data(#"{"id":1,"date":0,"temperature":12,"kind":"rain","isDay":true,"daylightKnown":true}"#.utf8)
        let old = try JSONDecoder().decode(HourForecast.self, from: data)
        #expect(old.precipitationMM == nil)
    }
}
