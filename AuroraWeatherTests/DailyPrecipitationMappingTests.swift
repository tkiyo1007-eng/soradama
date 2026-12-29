import Foundation
import Testing
@testable import AuroraWeather

struct DailyPrecipitationMappingTests {
    private func bundle(
        start: Date, zone: String = "Asia/Tokyo", offset: Int = 32_400,
        days: [Double], hours: [Int], codes: [Int?],
        probabilities: [Double?]?, amounts: [Double?]?
    ) throws -> WeatherBundle {
        let current = ForecastResponse.Current(
            time: start.timeIntervalSince1970, temperature: 5, humidity: 70, apparentTemperature: 4,
            isDay: 0, precipitation: 0, weatherCode: 3, windSpeed: 1, windDirection: 90, pressure: 1010, uvIndex: nil
        )
        let hourly = ForecastResponse.Hourly(
            time: hours.map { start.timeIntervalSince1970 + Double($0) * 3600 },
            temperature: hours.map { _ in 5 }, weatherCode: codes, precipitationProbability: probabilities,
            uvIndex: nil, visibility: nil, precipitation: amounts
        )
        let daily = ForecastResponse.Daily(
            time: days, weatherCode: days.map { _ in 61 }, temperatureMax: days.map { _ in 9 },
            temperatureMin: days.map { _ in 3 }, sunrise: [], sunset: [],
            precipitationProbabilityMax: days.map { _ in 95 }
        )
        return try WeatherService.bundle(from: .init(
            latitude: 0, longitude: 0, timezone: zone, utcOffsetSeconds: offset,
            current: current, hourly: hourly, daily: daily
        ))
    }

    @Test("日別は全期間を使い、翌日0時の量は前日に、天気は開始時刻に合わせる")
    func fullForecastAndMidnight() throws {
        let start = try #require(ISO8601DateFormatter().date(from: "2026-12-29T00:00:00+09:00"))
        let days = (0..<10).map { start.timeIntervalSince1970 + Double($0) * 86400 }
        let hours = Array((0..<240).reversed())
        let weather = try bundle(
            start: start, days: days, hours: hours, codes: hours.map { $0 == 23 ? 71 : 61 },
            probabilities: hours.map { _ in 70 }, amounts: hours.map { $0 == 24 ? 2.5 : 0 }
        )
        #expect(weather.hours.count == 25)
        #expect(weather.days.count == 10)
        let first = try #require(weather.days.first?.precipitationHours)
        #expect(first.count == 24)
        #expect(first.first?.end == start.addingTimeInterval(3600))
        #expect(first.last == PrecipitationHour(end: start.addingTimeInterval(86400), probability: 70,
                                                millimeters: 2.5, kind: .snow))
        #expect(weather.days[1].precipitationHours?.first?.kind == .rain)
        #expect(weather.days[1].precipitationHours?.first?.millimeters == 0)
        #expect(weather.days.last?.precipitationHours?.count == 23)
        #expect(weather.days.last?.precipitationProbability == 95)
        let data = try JSONEncoder().encode(weather)
        let restored = try JSONDecoder().decode(WeatherBundle.self, from: data)
        #expect(restored.days.map(\.precipitationHours) == weather.days.map(\.precipitationHours))
    }

    @Test("重複はどちらも使わず、欠測・不正な値を確率、量、天気ごとに切り分ける")
    func duplicatesAndIndependentGaps() throws {
        let start = try #require(ISO8601DateFormatter().date(from: "2026-12-29T00:00:00+09:00"))
        let weather = try bundle(
            start: start, days: [start.timeIntervalSince1970], hours: [0, 2, 1, 2, 3, 4, 5, 6, 7],
            codes: [71, 61, 61, nil, 999, 51],
            probabilities: [0, 90, 101, nil, 0, .infinity, 20],
            amounts: [0, 10, 0, nil, -1, 1, .nan, 0.4, nil]
        )
        let slots = try #require(weather.days.first?.precipitationHours)
        #expect(slots.map(\.end) == [1, 3, 4, 5, 6].map { start.addingTimeInterval(Double($0) * 3600) })
        #expect(slots.map(\.probability) == [nil, 0, nil, 20, nil])
        #expect(slots.map(\.millimeters) == [0, nil, 1, nil, 0.4])
        #expect(slots.map(\.kind) == [.snow, nil, nil, .drizzle, nil])
    }

    @Test("降水データがない日は旧キャッシュと同じく日最大だけを保持する")
    func absentPrecipitation() throws {
        let start = try #require(ISO8601DateFormatter().date(from: "2026-12-29T00:00:00+09:00"))
        let forecast = try bundle(start: start, days: [start.timeIntervalSince1970], hours: [0, 1],
                                  codes: [61, 61], probabilities: nil, amounts: nil)
        let day = try #require(forecast.days.first)
        #expect(day.precipitationHours == nil)
        #expect(day.precipitationProbability == 95)
        let encoded = try JSONEncoder().encode(day)
        let json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(json["precipitationHours"] == nil)
        #expect(try JSONDecoder().decode(DayForecast.self, from: encoded).precipitationHours == nil)
    }

    @Test("ニューヨークの夏時間開始日は23時間、終了日は25時間を取り込む")
    func daylightSavingBoundaries() throws {
        let formatter = ISO8601DateFormatter()
        for (midnight, offset, count) in [("2026-03-08T05:00:00Z", -14400, 23), ("2026-11-01T04:00:00Z", -18000, 25)] {
            let start = try #require(formatter.date(from: midnight))
            let end = start.addingTimeInterval(Double(count) * 3600)
            let hours = Array(0...26)
            // 提供元の日別は、その地域の固定オフセットで 24 時間刻み。
            let weather = try bundle(
                start: start, zone: "America/New_York", offset: offset,
                days: [end.timeIntervalSince1970 - 86400, end.timeIntervalSince1970],
                hours: hours, codes: hours.map { _ in 61 }, probabilities: nil, amounts: hours.map { _ in 1 }
            )
            let slots = try #require(weather.days.first?.precipitationHours)
            #expect(slots.count == count)
            #expect(slots.last?.end == end)
            #expect(weather.days.last?.precipitationHours?.first?.end == end.addingTimeInterval(3600))
        }
    }
}
