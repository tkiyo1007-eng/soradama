import Foundation
import Testing
@testable import AuroraWeather

/// 専用Simulatorの保存領域だけを使用する統合テスト。
@Suite(.serialized) struct OrbTodayForecastTests {
    @Test("今日の日別予報がなければ翌日の天気を今日の空玉に使わない")
    func missingTodayDoesNotUseTomorrow() throws {
        let now = Date()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let day = DayForecast(id: 1, date: tomorrow, kind: .snow, tempMax: -3, tempMin: -10, precipitationProbability: 90)
        let bundle = WeatherBundle(fetchedAt: now, timeZoneID: "Asia/Tokyo", temperature: 15,
            apparentTemperature: 15, kind: .clear, isDay: true, humidity: 50, windSpeed: 3,
            windDirection: 0, pressure: 1013, uvIndex: nil, visibility: nil,
            sunrise: now.addingTimeInterval(-3600), sunset: now.addingTimeInterval(3600), hours: [], days: [day])
        OrbStore.shared.recordToday(from: bundle, placeName: "QA", latitude: 35)
        let orb = try #require(OrbStore.shared.orbs[DailyOrb.key(for: now)])
        #expect(orb.kind == .clear)
        #expect(orb.tempMax == 15 && orb.tempMin == 15)
        #expect(orb.precipProbability == nil)
    }

    @Test("日別予報の順序が違っても地点の今日を空玉に使う")
    func choosesTodayWhenForecastsAreOutOfOrder() throws {
        let now = Date()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let future = DayForecast(id: 1, date: tomorrow, kind: .snow, tempMax: -3, tempMin: -10, precipitationProbability: 90)
        let today = DayForecast(id: 2, date: now, kind: .rain, tempMax: 18, tempMin: 10, precipitationProbability: 70)
        let bundle = WeatherBundle(fetchedAt: now, timeZoneID: "Asia/Tokyo", temperature: 15,
            apparentTemperature: 15, kind: .clear, isDay: true, humidity: 50, windSpeed: 3,
            windDirection: 0, pressure: 1013, uvIndex: nil, visibility: nil,
            sunrise: now.addingTimeInterval(-3600), sunset: now.addingTimeInterval(3600), hours: [], days: [future, today])
        OrbStore.shared.recordToday(from: bundle, placeName: "QA", latitude: 35)
        let orb = try #require(OrbStore.shared.orbs[DailyOrb.key(for: now)])
        #expect(orb.kind == .rain)
        #expect(orb.tempMax == 18 && orb.tempMin == 10)
        #expect(orb.precipProbability == 70)
    }
}
