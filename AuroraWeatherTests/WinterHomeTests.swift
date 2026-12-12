import Foundation
import Testing
import UIKit
@testable import AuroraWeather

struct WinterHomeTests {
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    let paris = TimeZone(identifier: "Europe/Paris")!

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    private func rows(start: Date, temperatures: [Double]) -> [HourForecast] {
        temperatures.enumerated().map { index, temperature in
            HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600),
                         temperature: temperature, kind: .clear, isDay: false,
                         precipitationProbability: nil)
        }
    }

    @Test func decemberBoundariesFollowJapanWhileDeviceIsInParis() {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = paris
        for (boundary, activeAfter) in [("2026-11-30T15:00:00Z", true), ("2026-12-31T15:00:00Z", false)] {
            let at = date(boundary)
            let before = at.addingTimeInterval(-1)
            #expect(SeasonalContext.nextRefresh(after: before, localCalendar: local) == at)
            #expect(SeasonalContext.live(now: before, calendar: local).isWinterHome != activeAfter)
            #expect(SeasonalContext.live(now: at, calendar: local).isWinterHome == activeAfter)
        }
        #expect(!SeasonalContext.live(now: date("2027-12-15T12:00:00Z")).isWinterHome)
    }

    @Test @MainActor func theFourDaylightArtworksRotateAtMidnightInJapan() {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = paris
        let start = date("2026-11-30T15:00:00Z")
        let cycle: [WinterDayScene] = [.frost, .lake, .windowLight, .birch]
        for offset in 0..<31 {
            let day = start.addingTimeInterval(Double(offset) * 86400)
            let next = day.addingTimeInterval(86400)
            let expected = SeasonalContext.live(now: day, calendar: local).winterScene
            #expect(expected == cycle[offset % cycle.count])
            #expect(SeasonalContext.live(now: next.addingTimeInterval(-1), calendar: local).winterScene == expected)
            #expect(SeasonalContext.nextRefresh(after: next.addingTimeInterval(-1), localCalendar: local) == next)
        }
        for scene in cycle {
            #expect(UIImage(named: scene.rawValue) != nil)
            for kind in WeatherKind.allCases {
                #expect(scene.matches(kind, at: .day) == (kind == .clear))
                #expect(scene.matches(kind, at: .dawn) == (kind == .clear && scene == .lake))
                #expect(!scene.matches(kind, at: .dusk))
                #expect(!scene.matches(kind, at: .night))
            }
        }
    }

    @Test func selectedCityAndUpcomingHoursDetermineOvernightLow() throws {
        // Tokyo 18:00 (Paris 10:00). Earliest equal minimum in each city's window wins.
        let start = date("2026-12-07T09:00:00Z")
        var temps = Array(repeating: 3.0, count: 25)
        temps[0] = -12
        temps[12] = -4
        temps[13] = -4
        temps[23] = -8
        let hours = rows(start: start, temperatures: temps)
        func forecast(_ now: Date, _ zone: TimeZone) throws -> OvernightLow {
            try #require(OvernightLow.forecast(hours: hours.reversed(), now: now, timeZone: zone))
        }
        #expect(try forecast(start, tokyo).hour.id == 0)
        let evening = start.addingTimeInterval(30)
        let low = try forecast(evening, tokyo)
        #expect(low.hour.id == 12 && !low.endsThisMorning)
        #expect(try forecast(evening, paris).hour.id == 23)
        let afterMidnight = start.addingTimeInterval(7 * 3600)
        #expect(try forecast(afterMidnight, tokyo).endsThisMorning)
        #expect(try forecast(afterMidnight, tokyo).hour.id == 12)
        let nine = start.addingTimeInterval(15 * 3600)
        #expect(try forecast(nine, tokyo).hour.id == 15)
        #expect(OvernightLow.forecast(hours: hours, now: nine.addingTimeInterval(1), timeZone: tokyo) == nil)
    }

    @Test func frostedSceneryNeedsColdAirOrASnowForecast() {
        let noon = date("2026-12-02T03:00:00Z")
        let season = SeasonalContext.live(now: noon)
        func forecast(_ kind: WeatherKind, _ temperature: Double) -> WeatherBundle {
            WeatherBundle(fetchedAt: noon, timeZoneID: "Asia/Tokyo", temperature: temperature,
                          apparentTemperature: temperature, kind: kind, isDay: true, humidity: 55,
                          windSpeed: 2, windDirection: 0, pressure: 1013, uvIndex: nil, visibility: nil,
                          sunrise: noon.addingTimeInterval(-5 * 3600), sunset: noon.addingTimeInterval(4 * 3600),
                          hours: [], days: [])
        }
        #expect(season.winterOrbScene(for: forecast(.clear, 4.9)) == .lake)
        #expect(season.winterOrbScene(for: forecast(.clear, 5)) == nil)
        #expect(!season.usesWinterScenery(for: forecast(.partlyCloudy, 18)))
        #expect(season.usesWinterScenery(for: forecast(.snow, 5)))
        #expect(season.winterOrbScene(for: forecast(.snow, 5)) == nil)
        #expect(!SeasonalContext.none.usesWinterScenery(for: forecast(.snow, -3)))
    }

    @Test @MainActor func prismDawnFollowsTheSelectedPlacesSunrise() {
        // 12月2日、東京の6:45。日の入りまでにUTCの日付が変わる。
        let rise = date("2026-12-01T21:45:00Z")
        let set = date("2026-12-02T07:30:00Z")
        func weather(zone: String = "Asia/Tokyo", sunrise: Date? = nil, sunset: Date? = nil,
                     kind: WeatherKind = .clear, isDay: Bool = true) -> WeatherBundle {
            WeatherBundle(fetchedAt: rise, timeZoneID: zone, temperature: 2, apparentTemperature: 1,
                          kind: kind, isDay: isDay, humidity: 55, windSpeed: 2, windDirection: 0,
                          pressure: 1013, uvIndex: nil, visibility: nil, sunrise: sunrise ?? rise,
                          sunset: sunset ?? set, hours: [], days: [])
        }
        let lake = WinterDayScene.lake
        let clear = weather()
        for (minutes, opacity) in [(-1.0, 0.0), (0, 1), (15, 1), (37.5, 0.5), (60, 0), (90, 0)] {
            #expect(lake.dawnOpacity(for: clear, at: rise.addingTimeInterval(minutes * 60)) == opacity)
        }
        let laterRise = rise.addingTimeInterval(30 * 60)
        #expect(lake.dawnOpacity(for: weather(sunrise: laterRise), at: rise) == 0)
        #expect(lake.dawnOpacity(for: weather(kind: .partlyCloudy), at: rise) == 0)
        for other in [WinterDayScene.frost, .windowLight, .birch] {
            #expect(other.dawnOpacity(for: clear, at: rise) == 0)
        }
        for unavailable in [weather(isDay: false), weather(kind: .snow), weather(sunset: rise),
                            weather(sunset: rise.addingTimeInterval(-60)), weather(zone: "UTC"),
                            weather(zone: "invalid/zone")] {
            #expect(lake.dawnOpacity(for: unavailable, at: rise) == 0)
        }
        #expect(lake.dawnOpacity(for: weather(sunset: rise.addingTimeInterval(300)),
                                 at: rise.addingTimeInterval(600)) == 0)
        #expect(UIImage(named: "DecemberPrismLakeDawn") != nil)
    }

    @Test @MainActor func onlySnowWeatherDrawsFlakesAndReducedMotionUsesFixedFrame() throws {
        for isWinter in [true, false] {
            for kind in WeatherKind.allCases {
                let moving = ForecastOrbScene.snowfall(kind: kind, isWinter: isWinter, reduceMotion: false)
                let still = ForecastOrbScene.snowfall(kind: kind, isWinter: isWinter, reduceMotion: true)
                if isWinter && kind == .snow {
                    #expect(try #require(moving).staticTime == nil)
                    #expect(try #require(still).staticTime == 0)
                } else {
                    #expect(moving == nil && still == nil)
                }
            }
        }
    }

    @Test func incompleteOrAmbiguousWindowHasNoLow() {
        let start = date("2026-12-07T09:00:00Z")
        let temps = Array(repeating: 1.0, count: 16)
        let complete = rows(start: start, temperatures: temps)
        for index in [0, 7, 15] {
            #expect(OvernightLow.forecast(hours: complete.filter { $0.id != index }, now: start, timeZone: tokyo) == nil)
        }
        #expect(OvernightLow.forecast(hours: complete + [complete[6]], now: start, timeZone: tokyo) == nil)
        #expect(OvernightLow.forecast(hours: rows(start: start, temperatures: [.nan] + temps.dropFirst()), now: start, timeZone: tokyo) == nil)
    }
}
