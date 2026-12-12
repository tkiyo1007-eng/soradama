import SwiftUI
import XCTest
@testable import AuroraWeather

@MainActor
final class OrbMaterialTests: XCTestCase {
    private static func orb(_ time: TimeOfDay, crystal: Bool) -> DailyOrb {
        DailyOrb(dateKey: "2026-11-18", kind: .partlyCloudy, tempMax: 17, tempMin: 7,
                 humidity: 65, precipProbability: 20, placeName: "見本",
                 isMilestone: crystal, timeOfDay: time)
    }

    private func forecast(kind: WeatherKind, isDay: Bool, at target: Date, zone: String = "Asia/Tokyo",
                          sunrise: Date? = nil, sunset: Date? = nil) -> WeatherBundle {
        let daily = DayForecast(id: 0, date: target, kind: .clear, tempMax: 12, tempMin: 2,
                                precipitationProbability: nil)
        return WeatherBundle(fetchedAt: target, timeZoneID: zone, temperature: 6, apparentTemperature: 5,
                             kind: kind, isDay: isDay, humidity: 68, windSpeed: 3, windDirection: 0,
                             pressure: 1012, uvIndex: nil, visibility: nil, sunrise: sunrise ?? target,
                             sunset: sunset ?? target, hours: [], days: [daily])
    }

    func testHomeUsesCurrentWeatherAndSelectedLocalDateEvenWithClearDailyForecast() throws {
        // The same forecast instant is December 2 in Tokyo and December 1 in Los Angeles.
        let target = try Date("2026-12-01T21:45:00Z", strategy: .iso8601)
        let families: [(WeatherKind, String, String)] = [
            (.clear, "Clear", "Night"), (.partlyCloudy, "Fair", "FairNight"),
            (.cloudy, "Cloud", "CloudNight"), (.fog, "Fog", "FogNight"),
            (.drizzle, "Drizzle", "DrizzleNight"), (.rain, "Rain", "RainNight"),
            (.snow, "Snow", "SnowNight"), (.thunderstorm, "Storm", "StormNight")
        ]
        for (kind, daylight, night) in families {
            let dayOrb = ForecastOrbAppearance(weather: forecast(kind: kind, isDay: true, at: target))
            let nightOrb = ForecastOrbAppearance(weather: forecast(kind: kind, isDay: false, at: target))
            XCTAssertEqual(dayOrb.kind, kind)
            XCTAssertEqual(dayOrb.artwork, .glass(kind == .snow ? "OrbSnowBLandscape" : "Orb\(daylight)CLandscape"))
            XCTAssertEqual(nightOrb.artwork, .glass(kind == .rain ? "OrbRainNightBLandscape" : "Orb\(night)CLandscape"))
        }
        let west = forecast(kind: .rain, isDay: false, at: target, zone: "America/Los_Angeles")
        XCTAssertEqual(ForecastOrbAppearance(weather: west).artwork, .glass("OrbRainNightLandscape"))
    }

    func testHomePanoramasRotateWithAllThreeGlassScenesOnTheForecastLocalDay() throws {
        for (kind, isDay, panorama, family, date) in [
            (WeatherKind.snow, true, HomeForecastPanorama.snowRiver, "OrbSnow", "2026-02-02T15:00:00Z"),
            (.rain, false, .rainBridge, "OrbRainNight", "2026-06-02T15:00:00Z")
        ] {
            let midnight = try Date(date, strategy: .iso8601)
            func artwork(_ time: Date) -> ForecastOrbAppearance.Artwork {
                ForecastOrbAppearance(weather: forecast(kind: kind, isDay: isDay, at: time)).artwork
            }
            let expected: [ForecastOrbAppearance.Artwork] = [
                .panorama(panorama), .glass(family + "Landscape"), .glass(family + "BLandscape"), .glass(family + "CLandscape")
            ]
            XCTAssertEqual(artwork(midnight.addingTimeInterval(-1)), expected[3])
            let missingZone = forecast(kind: kind, isDay: isDay, at: midnight, zone: "Invalid/Zone")
            XCTAssertEqual(ForecastOrbAppearance(weather: missingZone).artwork, .glass(family + "Landscape"))
            for offset in 0..<8 {
                let day = midnight.addingTimeInterval(Double(offset) * 86_400)
                XCTAssertEqual(artwork(day), expected[offset % 4])
                XCTAssertEqual(artwork(day.addingTimeInterval(86_399)), expected[offset % 4])
            }
            let image = try XCTUnwrap(UIImage(named: panorama.rawValue))
            XCTAssertGreaterThan(image.size.width / image.size.height, 2)
        }
        for kind in WeatherKind.allCases {
            for time in TimeOfDay.allCases {
                let expected = (kind == .snow && time == .day) || (kind == .rain && time == .night)
                XCTAssertEqual(HomeForecastPanorama(kind: kind, timeOfDay: time) != nil, expected)
            }
        }
    }

    func testHomeTwilightUsesTargetTimeAndConsistentLocalSunEvents() throws {
        let rise = try Date("2026-12-01T21:30:00Z", strategy: .iso8601)
        let set = try Date("2026-12-02T07:30:00Z", strategy: .iso8601)
        func light(at target: Date, isDay: Bool = true, zone: String = "Asia/Tokyo",
                   sunset: Date? = nil) -> TimeOfDay {
            ForecastOrbAppearance(weather: forecast(kind: .clear, isDay: isDay, at: target,
                                                    zone: zone, sunrise: rise, sunset: sunset ?? set)).timeOfDay
        }
        XCTAssertEqual(light(at: rise.addingTimeInterval(900)), .dawn)
        XCTAssertEqual(light(at: rise.addingTimeInterval(7200)), .day)
        XCTAssertEqual(light(at: set.addingTimeInterval(-900)), .dusk)
        XCTAssertEqual(light(at: set.addingTimeInterval(900), isDay: false), .night)
        XCTAssertEqual(light(at: rise, sunset: rise), .day)
        XCTAssertEqual(light(at: rise, zone: "UTC"), .day)
    }

    func testEveryWeatherSceneIsBundledAndDecodable() throws {
        var names = Set<String>()
        // Three consecutive days spanning leap day and the month boundary use all three scenes.
        for kind in WeatherKind.allCases {
            for time in TimeOfDay.allCases {
                var scenes = Set<String>()
                for day in ["2024-02-28", "2024-02-29", "2024-03-01"] {
                    let orb = DailyOrb(dateKey: day, kind: kind, tempMax: 7, tempMin: 2,
                                       humidity: 66, precipProbability: nil, placeName: "見本", timeOfDay: time)
                    let name = OrbView(orb: orb).landscapeName
                    XCTAssertEqual(name.contains("Night"), time == .night, name)
                    XCTAssertTrue(scenes.insert(name).inserted, "\(kind), \(time), \(day)")
                    if names.insert(name).inserted {
                        let image = try XCTUnwrap(UIImage(named: name), name)
                        XCTAssertGreaterThan(image.size.width * image.scale, 390, name)
                    }
                }
            }
        }
        let weather = ["Fair", "Cloud", "Fog", "Drizzle", "Rain", "Snow", "Storm"]
        let families = ["Clear", "Twilight", "Night"] + weather + weather.map { $0 + "Night" }
        let expected = families.flatMap { family in ["", "B", "C"].map { "Orb\(family)\($0)Landscape" } }
        XCTAssertEqual(names, Set(expected))
    }

    func testLegacyRecordKeepsItsSceneInTheCalendarAndDetail() throws {
        let stored = Data(#"{"dateKey":"2026-11-20","kind":"drizzle","tempMax":7,"tempMin":2,"humidity":66,"placeName":"見本"}"#.utf8)
        let orb = try JSONDecoder().decode(DailyOrb.self, from: stored)
        let expected = DailyOrb(dateKey: "2026-11-20", kind: .drizzle, tempMax: 7, tempMin: 2,
                                humidity: 66, precipProbability: nil, placeName: "見本", timeOfDay: .day)
        let thumbnail = OrbView(orb: orb, size: 38, animated: false).landscapeName
        let detail = OrbView(orb: expected, size: 150).landscapeName
        XCTAssertTrue(thumbnail.hasPrefix("OrbDrizzle"))
        XCTAssertEqual(thumbnail, detail)
        XCTAssertEqual(orb, expected)
    }

    func testShoreMatchesRecordedConditionsAndEachBackgroundIsBundled() throws {
        let clearSkies: [(TimeOfDay, OrbShore)] = [(.dawn, .dawn), (.day, .day), (.dusk, .dusk), (.night, .night)]
        for (time, light) in clearSkies {
            XCTAssertEqual(OrbShore(kind: .clear, time: time), light)
            XCTAssertEqual(OrbShore(kind: .partlyCloudy, time: time), light)
            XCTAssertEqual(OrbShore(kind: .cloudy, time: time), .cloud)
            XCTAssertEqual(OrbShore(kind: .fog, time: time), .mist)
            XCTAssertEqual(OrbShore(kind: .drizzle, time: time), .rain)
            XCTAssertEqual(OrbShore(kind: .rain, time: time), .rain)
            XCTAssertEqual(OrbShore(kind: .thunderstorm, time: time), .rain)
            XCTAssertEqual(OrbShore(kind: .snow, time: time), .snow)
        }
        for shore in OrbShore.allCases {
            let image = try XCTUnwrap(UIImage(named: shore.rawValue), shore.rawValue)
            XCTAssertGreaterThanOrEqual(image.size.width * image.scale, 1000, shore.rawValue)
        }
    }

    /// Static export must keep both the recorded sky and its material at each production size.
    func testStaticOrbsRetainSkyAndMaterialAtBothSizes() throws {
        for size: CGFloat in [38, 150] {
            var images = Set<Data>()
            for crystal in [false, true] {
                for time in [TimeOfDay.day, .dusk, .night] {
                    let renderer = ImageRenderer(content: OrbView(orb: Self.orb(time, crystal: crystal), size: size, animated: false))
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.uiImage)
                    XCTAssertEqual(image.size.width, size)
                    XCTAssertTrue(images.insert(try XCTUnwrap(image.pngData())).inserted)
                }
            }
        }
        let samples = HStack(spacing: 20) {
            ForEach([false, true], id: \.self) { crystal in
                VStack(spacing: 16) {
                    OrbView(orb: Self.orb(.dusk, crystal: crystal), size: 150, animated: false)
                    HStack(spacing: 9) {
                        ForEach([TimeOfDay.day, .dusk, .night], id: \.self) { time in
                            OrbView(orb: Self.orb(time, crystal: crystal), size: 38, animated: false)
                        }
                    }
                }
            }
        }
        .padding(24)
        .background(Color(red: 0.055, green: 0.08, blue: 0.15))
        let renderer = ImageRenderer(content: samples)
        renderer.scale = 3
        let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        attachment.name = "dew-quartz"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
