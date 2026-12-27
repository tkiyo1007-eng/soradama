#if DEBUG && targetEnvironment(simulator)
import Foundation
import XCTest
@testable import AuroraWeather

final class ForecastComparisonTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1798318800) // 2026-12-27 06:00 JST
    private let place = SavedPlace(name: "QA", detail: "", latitude: 0, longitude: 0)

    private func row(_ date: Date, _ temperature: Double = 10, chance: Double? = 12,
                     daylight: Bool = true) -> HourForecast {
        HourForecast(id: Int(date.timeIntervalSince1970), date: date, temperature: temperature,
                     kind: .rain, isDay: true, precipitationProbability: chance, daylightKnown: daylight)
    }

    private func data(_ hours: [HourForecast], zone: String = "Asia/Tokyo", at date: Date? = nil) -> WeatherBundle {
        let time = date ?? now
        return WeatherBundle(fetchedAt: time, timeZoneID: zone, temperature: 2, apparentTemperature: 0,
                             kind: .cloudy, isDay: true, humidity: 70, windSpeed: 1, windDirection: 0,
                             pressure: 1010, uvIndex: nil, visibility: nil, sunrise: time, sunset: time,
                             hours: hours, days: [])
    }

    func testEveningForecastAndUnits() throws {
        let evening = now.addingTimeInterval(12 * 3600)
        let local = ComparisonForecast(place: place, weather: data([row(evening, 4)]))
        let other = SavedPlace(name: "QA 2", detail: "", latitude: -1, longitude: 1)
        let away = ComparisonForecast(place: other, weather: data([row(evening, -1)]))
        let instant = local.instants(from: now)[12]
        let readings = try [local, away].map { try XCTUnwrap($0.reading(at: instant, now: now)) }
        XCTAssertEqual(readings.map(\.date), [evening, evening])
        XCTAssertEqual(readings.map { $0.orb.placeName }, ["QA", "QA 2"])
        XCTAssertEqual(readings.map { $0.orb.hemisphere }, [.northern, .southern])
        XCTAssertEqual(readings.map { UnitSystem.celsius.roundedTemperature($0.temperature) }, [4, -1])
        XCTAssertEqual(readings.map { UnitSystem.fahrenheit.roundedTemperature($0.temperature) }, [39, 30])
    }

    func testCommonInstantUsesEachLocalCalendarAndFollowingHourProbability() throws {
        let morning = now.addingTimeInterval(2 * 3600) // 08:00 JST, 18:00 EST on the previous date
        let local = ComparisonForecast(place: place, weather: data([row(morning, 4)]))
        var other = data([row(morning, -3, chance: 12)], zone: "America/New_York")
        other.additionalMorningHours = [row(morning.addingTimeInterval(3600), chance: 84)]
        let abroad = ComparisonForecast(place: place, weather: other)
        let instant = local.instants(from: now)[2]
        XCTAssertEqual(instant, abroad.instants(from: now)[2])
        XCTAssertNotEqual(instant.hourLabel(in: other.timeZone), instant.hourLabel(in: TimeZone(identifier: "Asia/Tokyo")!))
        let east = try XCTUnwrap(local.reading(at: instant, now: now))
        let west = try XCTUnwrap(abroad.reading(at: instant, now: now))
        XCTAssertEqual(east.date, west.date)
        XCTAssertEqual(east.orb.dateKey, "2026-12-27")
        XCTAssertEqual(west.orb.dateKey, "2026-12-26")
        XCTAssertNil(east.probability)
        XCTAssertEqual(west.probability, 84)
        XCTAssertEqual(west.temperature, -3)
    }

    func testOneDayWindowUsesElapsedHoursAndSkipsOvernightWrap() {
        let city = ComparisonForecast(place: place, weather: data([row(now)]))
        let times = city.instants(from: now)
        XCTAssertEqual(times.count, 24)
        XCTAssertEqual(times.first, now)
        XCTAssertEqual(times.last, now.addingTimeInterval(23 * 3600))
        XCTAssertTrue(zip(times, times.dropFirst()).allSatisfy { $1.timeIntervalSince($0) == 3600 })
    }

    func testSpringSkipsMissingHourAndFallDistinguishesRepeatedHours() throws {
        let iso = ISO8601DateFormatter()
        let spring = try XCTUnwrap(iso.date(from: "2026-03-08T01:00:00-05:00"))
        let three = try XCTUnwrap(iso.date(from: "2026-03-08T03:00:00-04:00"))
        let skipped = ComparisonForecast(place: place, weather: data([row(three)], zone: "America/New_York", at: spring))
        XCTAssertEqual(skipped.instants(from: spring)[1], three)
        let first = try XCTUnwrap(iso.date(from: "2026-11-01T01:00:00-04:00"))
        let second = try XCTUnwrap(iso.date(from: "2026-11-01T01:00:00-05:00"))
        let repeated = ComparisonForecast(place: place, weather: data([row(first, 5), row(second, 9)], zone: "America/New_York", at: first))
        let times = repeated.instants(from: first)
        XCTAssertEqual(Array(times.prefix(2)), [first, second])
        XCTAssertEqual(repeated.reading(at: times[0], now: first)?.temperature, 5)
        XCTAssertEqual(repeated.reading(at: times[1], now: first)?.temperature, 9)
        let zone = try XCTUnwrap(repeated.weather?.timeZone)
        XCTAssertEqual(ForecastTimeLabels.repeatedTimeOffset(first, among: times, in: zone), "UTC-4")
        XCTAssertEqual(ForecastTimeLabels.repeatedTimeOffset(second, among: times, in: zone), "UTC-5")
    }

    func testOffsetForecastsAreNeverRoundedIntoAFalseMatch() {
        let local = ComparisonForecast(place: place, weather: data([row(now)]))
        let other = ComparisonForecast(place: place, weather: data([row(now.addingTimeInterval(1800))], zone: "Asia/Kolkata"))
        let instant = local.instants(from: now).first
        XCTAssertEqual(other.instants(from: now).first, now.addingTimeInterval(1800))
        XCTAssertNil(other.reading(at: instant, now: now))
    }

    func testMissingAndDuplicateForecastsAreNotFilledIn() throws {
        let later = now.addingTimeInterval(3600)
        for hours in [[row(later)], [row(now), row(now, 14)], [row(now, .nan)], [row(now, daylight: false)]] {
            let forecast = ComparisonForecast(place: place, weather: data(hours))
            XCTAssertNil(forecast.reading(at: now, now: now))
        }
        for hours in [[row(now)], [row(now), row(later, chance: 110)], [row(now), row(later), row(later)]] {
            let forecast = ComparisonForecast(place: place, weather: data(hours))
            let reading = try XCTUnwrap(forecast.reading(at: now, now: now))
            XCTAssertNil(reading.probability)
            XCTAssertNil(reading.orb.precipProbability)
        }
        let dry = ComparisonForecast(place: place, weather: data([row(now), row(later, chance: 0)]))
        XCTAssertEqual(dry.reading(at: now, now: now)?.probability, 0)
    }

    func testSavedStaleUnconfirmedAndInvalidDataCannotBeCompared() {
        let valid = data([row(now)])
        let old = now.addingTimeInterval(-3600)
        let cases: [(ComparisonForecast, ComparisonForecast.Availability)] = [
            (.init(place: place, weather: nil), .unavailable),
            (.init(place: place, weather: nil, isLoading: true), .loading),
            (.init(place: place, weather: valid, isUnconfirmed: true), .unconfirmed),
            (.init(place: place, weather: valid, isSaved: true), .saved(now)),
            (.init(place: place, weather: data([row(now)], at: old)), .stale(old)),
            (.init(place: place, weather: data([row(now)], at: now.addingTimeInterval(-21600))), .expired),
            (.init(place: place, weather: data([row(now)], at: now.addingTimeInterval(1801))), .expired),
            (.init(place: place, weather: data([row(now)], zone: "Invalid/QA")), .unavailable),
            (.init(place: place, weather: valid, isSaved: true, deadline: now), .expired),
            (.init(place: place, weather: valid, savedAt: now.addingTimeInterval(1)), .expired)
        ]
        for (source, expected) in cases {
            XCTAssertEqual(source.availability(at: now), expected)
            XCTAssertTrue(source.instants(from: now).isEmpty)
            XCTAssertNil(source.reading(at: now, now: now))
        }
    }

    func testPastOrUnmatchedTimeDoesNotSelectAdjacentValue() {
        let source = ComparisonForecast(place: place, weather: data([row(now)]))
        XCTAssertEqual(source.instants(from: now.addingTimeInterval(59)).first, now)
        XCTAssertEqual(source.instants(from: now.addingTimeInterval(60)).first, now.addingTimeInterval(3600))
        XCTAssertNil(source.reading(at: now, now: now.addingTimeInterval(60)))
        XCTAssertNil(source.reading(at: now.addingTimeInterval(60), now: now))
        XCTAssertNil(source.reading(at: nil, now: now))
    }

    @MainActor
    func testRegisteredOnlyReadsExistingPagesAndDoesNotFetchOrSelect() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RejectComparisonRequests.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let other = SavedPlace(name: "QA 2", detail: "", latitude: 1, longitude: 1)
        let sample = data([row(now)])
        let model = WeatherViewModel(qaPlace: place, service: WeatherService(session: session),
            cache: WeatherCache(fileURL: file), cached: sample, additionalPlaces: [other],
            updateHomeAlerts: { _, _ in XCTFail("比較画面が通知を更新しました") })
        model.qaResolveLocation = { XCTFail("比較画面が測位を要求しました"); throw URLError(.cancelled) }
        for _ in 0..<3 {
            let pages = ComparisonForecast.registered(model)
            XCTAssertEqual(pages.map(\.id), [place.id, other.id])
            XCTAssertEqual(pages.first?.availability(at: now), .saved(now))
            XCTAssertEqual(pages.last?.availability(at: now), .unavailable)
            XCTAssertNil(pages.last?.weather)
        }
        await Task.yield()
        XCTAssertEqual(model.qaEnsureLoadedCalls, 0)
        XCTAssertTrue(model.loadingIDs.isEmpty)
        XCTAssertEqual(model.selectionID, place.id)
        XCTAssertEqual(model.pages, [place, other])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}

private final class RejectComparisonRequests: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        XCTFail("比較画面が追加の通信を開始しました")
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}
#endif
