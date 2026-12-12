import Foundation
import Testing
@testable import AuroraWeather

struct WatchFutureHoursTests {
    private func date(_ string: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: string))
    }

    private func bundle(zone: String, times: [Date]) -> WeatherBundle {
        let hours = times.enumerated().map { index, date in
            HourForecast(id: index, date: date, temperature: Double(index), kind: .clear,
                         isDay: true, precipitationProbability: nil)
        }
        let sample = times.first ?? Date(timeIntervalSince1970: 0)
        return WeatherBundle(fetchedAt: sample, timeZoneID: zone, temperature: 0,
                             apparentTemperature: 0, kind: .clear, isDay: true,
                             humidity: 50, windSpeed: 1, windDirection: 0, pressure: 1000,
                             uvIndex: nil, visibility: nil, sunrise: sample, sunset: sample,
                             hours: hours, days: [])
    }

    @Test("毎時後半でも次の予報を飛ばさない")
    func keepsNextHourAfterHalfPast() throws {
        let times = try ["2026-11-10T10:00:00Z", "2026-11-10T11:00:00Z", "2026-11-10T12:00:00Z"].map(date)
        #expect(try bundle(zone: "UTC", times: times).futureHourForecasts(from: date("2026-11-10T10:45:00Z")).map(\.id) == [1, 2])
    }

    @Test("現在の時間帯が欠測しても最初の予報を残す")
    func missingCurrentHourKeepsFirstFuture() throws {
        let next = try date("2026-11-10T11:00:00Z")
        let now = try date("2026-11-10T10:15:00Z")
        #expect(bundle(zone: "UTC", times: [next]).futureHourForecasts(from: now).map(\.id) == [0])
        #expect(bundle(zone: "UTC", times: []).futureHourForecasts(from: now).isEmpty)
    }

    @Test("保存済みの時間別予報は日付順で表示し、重複時刻は選ばない")
    func cachedHoursAreOrderedWithoutChoosingDuplicates() throws {
        let times = try ["2026-11-10T12:00:00Z", "2026-11-10T11:00:00Z", "2026-11-10T11:00:00Z",
                         "2026-11-10T10:00:00Z", "2026-11-10T13:00:00Z"].map(date)
        let original = bundle(zone: "UTC", times: times)
        let restored = try JSONDecoder().decode(WeatherBundle.self, from: JSONEncoder().encode(original))
        let now = try date("2026-11-10T10:15:00Z")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        #expect(restored.hours.map(\.date) == times)
        #expect(HourlyForecastCard.hoursForDisplay(restored.hours, now: now, calendar: calendar).map(\.id) == [3, 0, 4])
        #expect(restored.futureHourForecasts(from: now).map(\.id) == [0, 4])
        #expect(TemperatureChartCard.hoursForDisplay(restored.hours, now: now, timeZone: .gmt).map(\.id) == [3, 0, 4])
    }

    @Test("ウィジェットは現在時刻が30分を過ぎても次の予報を飛ばさない")
    func widgetSamplesStartAtNextHour() throws {
        let start = try date("2026-11-10T10:00:00Z")
        let times = (0...8).map { start.addingTimeInterval(Double($0) * 3_600) }
        let weather = bundle(zone: "UTC", times: times)
        for minutes in [15.0, 30.0, 45.0, 59.0] {
            #expect(weather.widgetHourForecasts(from: start.addingTimeInterval(minutes * 60)).map(\.id) == [1, 3, 5, 7])
        }
        let noCurrent = bundle(zone: "UTC", times: Array(times.dropFirst()))
        #expect(noCurrent.widgetHourForecasts(from: start.addingTimeInterval(15 * 60)).map(\.date) == [times[1], times[3], times[5], times[7]])
    }

    @Test("ウィジェットは乱れた保存済み時刻を並べ替え重複を除く")
    func widgetSamplesSortAndRejectDuplicateHours() throws {
        let times = try ["2026-11-10T13:00:00Z", "2026-11-10T11:00:00Z", "2026-11-10T11:00:00Z",
                         "2026-11-10T12:00:00Z", "2026-11-10T14:00:00Z"].map(date)
        let weather = bundle(zone: "UTC", times: times)
        let now = try date("2026-11-10T10:45:00Z")
        #expect(weather.widgetHourForecasts(from: now).map(\.date) == [times[3], times[4]])
    }

    @Test("ウィジェットは夏時間の繰り返しと30分の時差でも次の時間を表示する")
    func widgetSamplesRespectLocalTimeTransitions() throws {
        let repeated = try ["2026-11-01T08:00:00Z", "2026-11-01T09:00:00Z", "2026-11-01T10:00:00Z"].map(date)
        let losAngeles = bundle(zone: "America/Los_Angeles", times: repeated)
        #expect(try losAngeles.widgetHourForecasts(from: date("2026-11-01T08:45:00Z")).map(\.date) == [repeated[1]])
        let halfHour = try ["2026-11-10T05:30:00Z", "2026-11-10T06:30:00Z"].map(date)
        let kolkata = bundle(zone: "Asia/Kolkata", times: halfHour)
        #expect(try kolkata.widgetHourForecasts(from: date("2026-11-10T05:45:00Z")).map(\.date) == [halfHour[1]])
    }

    @Test("ウィジェットで選んだ30分単位の現地時刻は分まで表示する")
    func widgetSampleKeepsMinutesAcrossHalfHourDST() throws {
        let zone = try #require(TimeZone(identifier: "Australia/Lord_Howe"))
        let forecast = try date("2026-04-04T14:30:00Z")
        let weather = bundle(zone: zone.identifier, times: [forecast])
        let selected = try #require(weather.widgetHourForecasts(from: forecast.addingTimeInterval(-4_200)).first)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        #expect(calendar.component(.minute, from: selected.date) == 30)
        #expect(ForecastTimeLabels.time(selected.date, in: weather.timeZone) == selected.date.timeLabel(in: zone))
        #expect(ForecastTimeLabels.time(selected.date, in: weather.timeZone) != selected.date.hourLabel(in: zone))
    }

    @Test("30分ずれの時間帯でも次の現地時間を表示する")
    func halfHourTimeZone() throws {
        let times = try ["2026-11-10T05:30:00Z", "2026-11-10T06:30:00Z"].map(date)
        #expect(try bundle(zone: "Asia/Kolkata", times: times).futureHourForecasts(from: date("2026-11-10T05:45:00Z")).map(\.id) == [1])
    }

    @Test("夏時間の終了で同じ時刻が繰り返されても次の時間を残す")
    func repeatedHourRemainsFuture() throws {
        let times = try ["2026-11-01T08:00:00Z", "2026-11-01T09:00:00Z", "2026-11-01T10:00:00Z"].map(date)
        #expect(try bundle(zone: "America/Los_Angeles", times: times).futureHourForecasts(from: date("2026-11-01T08:45:00Z")).map(\.id) == [1, 2])
    }

    @Test("表示数は6件まで")
    func limitsRows() throws {
        let start = try date("2026-11-10T10:00:00Z")
        let times = (0...8).map { start.addingTimeInterval(Double($0) * 3600) }
        #expect(bundle(zone: "UTC", times: times).futureHourForecasts(from: start).map(\.id) == [1, 2, 3, 4, 5, 6])
    }

    @Test("表示時刻から1時間の降水確率と欠測を対応させる")
    func nextHourPrecipitationAndMissingValue() throws {
        let start = try date("2026-11-10T11:00:00Z")
        let hours = [
            HourForecast(id: 0, date: start, temperature: 20, kind: .clear, isDay: true, precipitationProbability: 10),
            HourForecast(id: 1, date: start.addingTimeInterval(3600), temperature: 19, kind: .cloudy, isDay: true, precipitationProbability: 70),
            HourForecast(id: 2, date: start.addingTimeInterval(7200), temperature: 18, kind: .rain, isDay: true, precipitationProbability: nil),
            HourForecast(id: 3, date: start.addingTimeInterval(10800), temperature: 17, kind: .rain, isDay: true, precipitationProbability: 0),
        ]
        #expect(PrecipitationProbability.starting(at: start, in: hours) == 70)
        #expect(PrecipitationProbability.starting(at: start.addingTimeInterval(3600), in: hours) == nil)
        #expect(PrecipitationProbability.starting(at: start.addingTimeInterval(7200), in: hours) == 0)
    }

    @Test("Watchの時間別確率は次の時刻を参照し、画面の丸めと欠測を揃える")
    func watchProbabilityUsesNextHourAndDisplayRounding() throws {
        let start = try date("2026-11-10T11:00:00Z")
        let hours = [
            HourForecast(id: 0, date: start, temperature: 20, kind: .clear, isDay: true, precipitationProbability: 90),
            HourForecast(id: 1, date: start.addingTimeInterval(3600), temperature: 19, kind: .cloudy, isDay: true, precipitationProbability: 19.5),
            HourForecast(id: 2, date: start.addingTimeInterval(7200), temperature: 18, kind: .rain, isDay: true, precipitationProbability: nil)
        ]
        #expect(PrecipitationProbability.displayedInteger(PrecipitationProbability.starting(at: start, in: hours)) == 20)
        #expect(PrecipitationProbability.displayedInteger(PrecipitationProbability.starting(at: hours[1].date, in: hours)) == nil)
        #expect(PrecipitationProbability.displayedInteger(PrecipitationProbability.starting(at: hours[2].date, in: hours)) == nil)
    }
}
