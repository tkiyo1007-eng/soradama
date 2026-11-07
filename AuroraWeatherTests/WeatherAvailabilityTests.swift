import Testing
import Foundation
@testable import AuroraWeather

/// JMAの補完取得に失敗したとき、欠測を降水なし・外干し日和と扱わない。
@MainActor
struct WeatherAvailabilityTests {
    @Test("時間別の降水確率は欠測と低い数値を区別する")
    func hourlyProbabilityDistinguishesMissingFromKnownValues() {
        #expect(HourlyForecastCard.precipitationText(nil) == "—")
        #expect(HourlyForecastCard.precipitationText(0) == "0%")
        #expect(HourlyForecastCard.precipitationText(19) == "19%")
        #expect(HourlyForecastCard.precipitationText(20) == "20%")
        #expect(HourlyForecastCard.precipitationText(100) == "100%")
        let base = "QA"
        #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: nil) == String(localized: "\(base)、降水確率は情報なし"))
        #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: 0) == String(localized: "\(base)、降水確率\(0)パーセント"))
        #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: 19) == String(localized: "\(base)、降水確率\(19)パーセント"))
        #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: 20) == String(localized: "\(base)、降水確率\(20)パーセント"))
    }
    @Test("不正な降水確率は情報なしとして表示し読み上げる")
    func invalidProbabilityIsUnavailable() {
        let base = "QA"
        for value in [-1.0, 101.0, Double.nan, Double.infinity, -Double.infinity] {
            #expect(HourlyForecastCard.validPrecipitationProbability(value) == nil)
            #expect(HourlyForecastCard.precipitationText(value) == "—")
            #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: value) == String(localized: "\(base)、降水確率は情報なし"))
        }
        #expect(HourlyForecastCard.validPrecipitationProbability(0) == 0)
        #expect(HourlyForecastCard.validPrecipitationProbability(100) == 100)
    }
    @Test("降水確率の欠測は0%と表示・読み上げしない")
    func missingUmbrellaProbability() {
        let view = UmbrellaIndexView(probability: nil)

        #expect(view.valueText == "—")
        #expect(view.accessibilityText == String(localized: "傘指数、情報なし。時間別予報が不足しています"))
        #expect(!view.accessibilityText.contains { $0.isNumber })
    }

    @Test("実際に0%の予報は欠測と区別して表示する")
    func knownZeroUmbrellaProbability() {
        let view = UmbrellaIndexView(probability: 0)

        #expect(view.valueText == "0")
        #expect(view.accessibilityText.contains("0"))
        #expect(view.accessibilityText.contains(String(localized: "不要でしょう")))
        #expect(!view.accessibilityText.contains(String(localized: "情報なし")))
    }

    @Test("降水確率が欠けている洗濯指数は採点・外干し推奨をしない")
    func missingLaundryProbability() {
        let view = LaundryIndexView(humidity: 50, windSpeed: 3, precipProbability: nil)

        #expect(LaundryIndexView.score(humidity: 50, windSpeed: 3, precipProbability: nil) == nil)
        #expect(view.valueText == "—")
        #expect(view.accessibilityText == String(localized: "洗濯指数、情報なし。時間別予報が不足しています"))
        #expect(!view.accessibilityText.contains { $0.isNumber })
    }

    @Test("降水確率がある洗濯指数は既存の採点と上下限を維持する")
    func knownLaundryProbabilityKeepsExistingScores() {
        #expect(LaundryIndexView.score(humidity: 50, windSpeed: 3, precipProbability: 0) == 100)
        #expect(LaundryIndexView.score(humidity: 50, windSpeed: 3, precipProbability: 50) == 56)
        #expect(LaundryIndexView.score(humidity: 100, windSpeed: 0, precipProbability: 100) == 0)

        let view = LaundryIndexView(humidity: 50, windSpeed: 3, precipProbability: 0)
        #expect(view.valueText == "100")
        #expect(view.accessibilityText.contains(String(localized: "よく乾きます")))
        #expect(!view.accessibilityText.contains(String(localized: "情報なし")))
    }
    @Test("傘と洗濯の判断は対象時間の予報がそろう場合だけ行う")
    func adviceRequiresCompleteHourlyCoverage() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func forecasts(_ values: [Double?]) -> [HourForecast] {
            values.enumerated().map { index, probability in
                HourForecast(id: index, date: now.addingTimeInterval(Double(index) * 3600), temperature: 20,
                             kind: .clear, isDay: true, precipitationProbability: probability)
            }
        }
        var values = Array<Double?>(repeating: 0, count: 14)
        values[9] = 80
        values[13] = 90
        #expect(DetailsGrid.adviceProbability(hours: forecasts(values), limit: 10, now: now) == 80)
        #expect(DetailsGrid.adviceProbability(hours: forecasts(values), limit: 14, now: now) == 90)
        values[5] = nil
        #expect(DetailsGrid.adviceProbability(hours: forecasts(values), limit: 10, now: now) == nil)
        #expect(DetailsGrid.adviceProbability(hours: forecasts(Array(values.prefix(9))), limit: 10, now: now) == nil)
        values[5] = 0
        values[5] = 101
        #expect(DetailsGrid.adviceProbability(hours: forecasts(values), limit: 10, now: now) == nil)
        values[5] = 0
        var gap = forecasts(values)
        gap.remove(at: 5)
        #expect(DetailsGrid.adviceProbability(hours: gap, limit: 10, now: now) == nil)
        #expect(DetailsGrid.adviceProbability(hours: Array(forecasts(values).dropFirst(2)), limit: 10, now: now) == nil)
        #expect(DetailsGrid.adviceProbability(hours: forecasts(values), limit: 0, now: now) == nil)
        #expect(DetailsGrid.adviceProbability(hours: forecasts(Array(repeating: 0, count: 10)), limit: 10, now: now) == 0)
    }

}

/// 日別予報がないときに、現在気温を今日の最高・最低として案内しない。
@MainActor
struct CurrentHeaderAvailabilityTests {
    /// 東京では11月6日0:30、ニューヨークでは11月5日10:30。
    private static let now = Date(timeIntervalSince1970: 1_793_892_600)

    @Test("今日が欠測なら空配列・昨日だけ・明日だけでも最高最低を補わない")
    func missingTodayDoesNotUseCurrentOrOtherDays() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let yesterday = try Self.day(5, in: zone, high: 24, low: 14)
        let tomorrow = try Self.day(7, in: zone, high: 18, low: 8)
        let placeName = "Header QA"
        for days in [[], [yesterday], [tomorrow], [yesterday, tomorrow]] {
            let weather = Self.bundle(timeZone: zone, days: days)
            let summary = CurrentHeaderView.temperatureSummary(
                placeName: placeName, weather: weather, degrees: Self.celsius, now: Self.now
            )
            #expect(!summary.hasDailyForecast)
            #expect(summary.high == "—")
            #expect(summary.low == "—")
            #expect(summary.accessibilityLabel == String(localized: "\(placeName)、\(weather.kind.label)、現在\(Self.celsius(weather.temperature))、今日の最高・最低気温は情報なし"))
        }
    }

    @Test("今日の最高最低がある場合は0度や氷点下も欠測と区別して読み上げる")
    func knownExtremaKeepValuesAndAccessibility() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let placeName = "Header QA"
        let cases: [(high: Double, low: Double, highText: String, lowText: String)] = [
            (25, 11, "25°", "11°"),
            (0, -8, "0°", "-8°"),
            (-1, -12, "-1°", "-12°"),
            (0, 0, "0°", "0°")
        ]
        for item in cases {
            let days = try [
                Self.day(5, in: zone, high: 24, low: 14),
                Self.day(6, in: zone, high: item.high, low: item.low),
                Self.day(7, in: zone, high: 18, low: 8)
            ]
            let weather = Self.bundle(timeZone: zone, days: days)
            let summary = CurrentHeaderView.temperatureSummary(
                placeName: placeName, weather: weather, degrees: Self.celsius, now: Self.now
            )
            #expect(summary.hasDailyForecast)
            #expect(summary.high == item.highText)
            #expect(summary.low == item.lowText)
            #expect(summary.accessibilityLabel == String(localized: "\(placeName)、\(weather.kind.label)、現在\(Self.celsius(weather.temperature))、最高\(item.highText)、最低\(item.lowText)"))
        }
    }

    @Test("華氏では既知の最高最低を変換し欠測はダッシュのままにする")
    func fahrenheitFormatsKnownValuesOnly() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let placeName = "Header QA"
        let today = try Self.day(6, in: zone, high: 10, low: -10)
        let known = Self.bundle(timeZone: zone, days: [today])
        let summary = CurrentHeaderView.temperatureSummary(
            placeName: placeName, weather: known, degrees: Self.fahrenheit, now: Self.now
        )
        #expect(summary.hasDailyForecast)
        #expect(summary.high == "50°")
        #expect(summary.low == "14°")
        let current = "68°", high = "50°", low = "14°"
        #expect(summary.accessibilityLabel == String(localized: "\(placeName)、\(known.kind.label)、現在\(current)、最高\(high)、最低\(low)"))

        let missing = Self.bundle(timeZone: zone, days: [])
        let missingSummary = CurrentHeaderView.temperatureSummary(
            placeName: placeName, weather: missing, degrees: Self.fahrenheit, now: Self.now
        )
        #expect(!missingSummary.hasDailyForecast)
        #expect(missingSummary.high == "—")
        #expect(missingSummary.low == "—")
        #expect(missingSummary.accessibilityLabel == String(localized: "\(placeName)、\(missing.kind.label)、現在\(current)、今日の最高・最低気温は情報なし"))
    }

    @Test("同じ瞬間でも都市の現地日付に合う最高最低を選ぶ")
    func forecastSelectionUsesCityLocalDay() throws {
        let cases = [
            (zone: "Asia/Tokyo", high: "8°", low: "-2°"),
            (zone: "America/New_York", high: "21°", low: "9°")
        ]
        for item in cases {
            let zone = try #require(TimeZone(identifier: item.zone))
            let days = try [
                Self.day(5, in: zone, high: 21, low: 9),
                Self.day(6, in: zone, high: 8, low: -2)
            ]
            let summary = CurrentHeaderView.temperatureSummary(
                placeName: "Header QA", weather: Self.bundle(timeZone: zone, days: days),
                degrees: Self.celsius, now: Self.now
            )
            #expect(summary.hasDailyForecast)
            #expect(summary.high == item.high)
            #expect(summary.low == item.low)
        }
    }

    private static func celsius(_ value: Double) -> String {
        "\(Int(UnitSystem.celsius.convert(value).rounded()))°"
    }

    private static func fahrenheit(_ value: Double) -> String {
        "\(Int(UnitSystem.fahrenheit.convert(value).rounded()))°"
    }

    private static func day(_ number: Int, in zone: TimeZone, high: Double, low: Double) throws -> DayForecast {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: number)))
        return DayForecast(id: number, date: date, kind: .cloudy, tempMax: high, tempMin: low, precipitationProbability: 0)
    }

    private static func bundle(timeZone: TimeZone, days: [DayForecast]) -> WeatherBundle {
        WeatherBundle(
            fetchedAt: now.addingTimeInterval(-3 * 3600), timeZoneID: timeZone.identifier,
            temperature: 20, apparentTemperature: 19, kind: .cloudy, isDay: false,
            humidity: 50, windSpeed: 3, windDirection: 180, pressure: 1013,
            uvIndex: nil, visibility: nil,
            sunrise: now.addingTimeInterval(6 * 3600), sunset: now.addingTimeInterval(17 * 3600),
            hours: [], days: days
        )
    }
}
