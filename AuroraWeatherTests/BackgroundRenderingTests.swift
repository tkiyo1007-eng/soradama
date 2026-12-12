import XCTest
import SwiftUI
@testable import AuroraWeather

@MainActor final class BackgroundRenderingTests: XCTestCase {
    /// 固定した地点と予報の対象時刻で比較する。端末の時計・設定・通信には依存しない。
    private func sample(_ kind: WeatherKind, minute: Int, validSun: Bool = true) -> WeatherBundle {
        let midnight = ISO8601DateFormatter().date(from: "2026-12-09T00:00:00+09:00")!
        let target = midnight.addingTimeInterval(Double(minute * 60))
        let hours = (0..<25).map { i in
            HourForecast(id: i, date: target.addingTimeInterval(Double(i * 3600)),
                         temperature: 4 + 4 * cos(Double(i) / 4), kind: kind,
                         isDay: (390..<1020).contains((minute + i * 60) % 1440),
                         precipitationProbability: [4, 5].contains(i) ? 70 : 10)
        }
        var days: [DayForecast] = []
        for i in 0..<10 {
            let probability: Double? = i == 3 ? nil : Double((i * 30) % 100)
            let dayKind = i == 0 ? kind : WeatherKind.allCases[i % WeatherKind.allCases.count]
            days.append(DayForecast(id: i, date: midnight.addingTimeInterval(Double(i * 86400)),
                                    kind: dayKind, tempMax: Double(10 + i % 4), tempMin: Double(i % 5 - 2),
                                    precipitationProbability: probability))
        }
        let rise = midnight.addingTimeInterval(390 * 60)
        return WeatherBundle(fetchedAt: target, timeZoneID: "Asia/Tokyo", temperature: 8,
                             apparentTemperature: 6, kind: kind, isDay: (390..<1020).contains(minute),
                             humidity: 65, windSpeed: 5, windDirection: 250, pressure: 1013,
                             uvIndex: 3, visibility: 8000, sunrise: rise,
                             sunset: validSun ? midnight.addingTimeInterval(1020 * 60) : rise,
                             hours: hours, days: days)
    }

    func testWinterTwilightFollowsLocalForecastAndRequiresSunEvents() throws {
        func render(_ minute: Int, sun: Bool) throws -> Data {
            let sky = WinterSky(weather: sample(.clear, minute: minute, validSun: sun))
                .frame(width: 120, height: 220)
            return try XCTUnwrap(ImageRenderer(content: sky).uiImage?.pngData())
        }
        // 日没から25分と3時間後。日の入りが不明なら、夜の色のままにする。
        XCTAssertEqual(try render(1045, sun: false), try render(1200, sun: false))
        XCTAssertNotEqual(try render(1045, sun: true), try render(1200, sun: true))
        XCTAssertNotEqual(try render(360, sun: true), try render(1045, sun: true))
    }

    func testGlassLightingAndWeatherMotionLimits() {
        XCTAssertEqual(GlassOptics.reflectance(at: 0), 0.04, accuracy: 0.0001)
        XCTAssertGreaterThan(GlassOptics.reflectance(at: 0.98), GlassOptics.reflectance(at: 0.8))
        XCTAssertEqual(GlassOptics.reflectance(at: 1), 1, accuracy: 0.0001)
        XCTAssertEqual(WeatherParticles.horizontalDrift(speed: .nan, direction: 0), 0)
        XCTAssertEqual(WeatherParticles.horizontalDrift(speed: 20, direction: 90), -1, accuracy: 0.001)
        XCTAssertEqual(WeatherParticles.horizontalDrift(speed: 6, direction: 270), 0.5, accuracy: 0.001)
        XCTAssertTrue(SkyMotionBudget(lowPower: true, thermal: .nominal).isPaused)
        XCTAssertTrue(SkyMotionBudget(lowPower: false, thermal: .serious).isPaused)
        XCTAssertTrue(SkyMotionBudget(lowPower: false, thermal: .fair, processors: 8).limited)
        XCTAssertFalse(SkyMotionBudget(lowPower: false, thermal: .nominal, processors: 6).isPaused)
    }

    func testHomeLightSamples() throws {
        let cases: [(String, WeatherKind, Int)] = [
            ("predawn", .clear, 360), ("morning", .clear, 420), ("noon", .clear, 720),
            ("sunset", .clear, 995), ("blue", .clear, 1045), ("night", .clear, 1200),
            ("clouds", .cloudy, 720), ("fog", .fog, 720), ("drizzle", .drizzle, 720),
            ("lightRain", .rain, 720), ("rain", .rain, 720), ("heavyRain", .rain, 720),
            ("snow", .snow, 720), ("storm", .thunderstorm, 720)
        ]
        for (name, kind, minute) in cases {
            var weather = sample(kind, minute: minute)
            if name == "lightRain" { weather.rainIntensity = .init(code: 61) }
            if name == "heavyRain" { weather.rainIntensity = .init(code: 65) }
            let view = CurrentHeaderView(placeName: "上越市", isCurrentLocation: false,
                                         weather: weather, degrees: UnitSystem.celsius.degrees,
                                         collapseProgress: 0, now: weather.fetchedAt,
                                         onChoosePlace: {}, onShowHour: { _ in })
                .environment(\.seasonalContext, SeasonalContext.live(now: weather.fetchedAt))
                .environment(\.locale, Locale(identifier: "ja_JP"))
                .frame(width: 390)
                .padding(.vertical, 22)
                .background(WinterSky(weather: weather))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertEqual(image.size.width, 390, accuracy: 1)
            let shot = XCTAttachment(image: image)
            shot.name = "light-" + name
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    func testForecastCardsInDaylight() async throws {
        let weather = sample(.partlyCloudy, minute: 720)
        let instant = weather.fetchedAt
        let degrees: (Double) -> String = { UnitSystem.celsius.degrees($0) }
        let cards = VStack(spacing: 14) {
            HourlyForecastCard(weather: weather, degrees: degrees, now: instant)
            DailyForecastCard(weather: weather, degrees: degrees, now: instant)
            DetailsGrid(weather: weather, degrees: degrees, units: .celsius, now: instant)
            TemperatureChartCard(weather: weather, units: .celsius, now: instant)
        }.padding(16).background(WinterSky(weather: weather))
            .environment(\.locale, Locale(identifier: "ja_JP"))
            .preferredColorScheme(.dark)
        let host = UIHostingController(rootView: cards)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        window.rootViewController = host
        window.makeKeyAndVisible()
        let size = host.sizeThatFits(in: CGSize(width: 390, height: 2600))
        window.frame = CGRect(origin: .zero, size: size)
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        XCTAssertLessThanOrEqual(size.width, 391)
        let shot = XCTAttachment(image: image)
        shot.name = "light-cards"
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testFractionalTimeZoneChartCapture() async throws {
        let parser = ISO8601DateFormatter()
        let start = try XCTUnwrap(parser.date(from: "2026-11-01T00:15:00Z"))
        let hours = (0...5).map { index in
            HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600),
                         temperature: 12 + Double(index), kind: .clear, isDay: true,
                         precipitationProbability: 10)
        }
        let weather = WeatherBundle(fetchedAt: start, timeZoneID: "Asia/Kathmandu", temperature: 12,
                                    apparentTemperature: 12, kind: .clear, isDay: true,
                                    humidity: 50, windSpeed: 2, windDirection: 0, pressure: 1013,
                                    uvIndex: nil, visibility: nil, sunrise: start, sunset: start,
                                    hours: hours, days: [])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let content = ScrollView {
            TemperatureChartCard(weather: weather, units: .celsius, now: start).padding()
        }.background(Color(red: 0.06, green: 0.08, blue: 0.17))
        let host = UIHostingController(rootView: content)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "fractional-zone-chart"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRepeatedHourlyForecastRendersOffsets() async throws {
        let parser = ISO8601DateFormatter()
        let start = try XCTUnwrap(parser.date(from: "2026-11-01T04:00:00Z"))
        let now = start.addingTimeInterval(1800)
        let hours = (0...5).map { index in
            HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600),
                         temperature: 12 + Double(index), kind: .clear, isDay: false,
                         precipitationProbability: 10)
        }
        let weather = WeatherBundle(fetchedAt: now, timeZoneID: "America/New_York", temperature: 12,
                                    apparentTemperature: 12, kind: .clear, isDay: false,
                                    humidity: 50, windSpeed: 2, windDirection: 0, pressure: 1013,
                                    uvIndex: nil, visibility: nil, sunrise: now, sunset: now,
                                    hours: hours, days: [])
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for size in [DynamicTypeSize.large, .accessibility5] {
            let content = ScrollView {
                HourlyForecastCard(weather: weather, degrees: { "\(Int($0))°" }, now: now).padding()
            }.background(Color(red: 0.06, green: 0.08, blue: 0.17)).environment(\.dynamicTypeSize, size)
            let host = UIHostingController(rootView: content)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(250))
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = size == .large ? "dst-hourly-standard" : "dst-hourly-maximum"
            attachment.lifetime = .keepAlways
            add(attachment)
            window.isHidden = true
        }

        for size in [DynamicTypeSize.large, .accessibility5] {
            let content = ScrollView {
                TemperatureChartCard(weather: weather, units: .celsius, now: now).padding()
            }.background(Color(red: 0.06, green: 0.08, blue: 0.17)).environment(\.dynamicTypeSize, size)
            let host = UIHostingController(rootView: content)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(250))
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = size == .large ? "dst-chart-standard" : "dst-chart-maximum"
            attachment.lifetime = .keepAlways
            add(attachment)
            window.isHidden = true
        }
    }

    func testBrightWeatherHeaderCaptures() async throws {
        let now = Date()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for kind in [WeatherKind.clear, .cloudy, .fog, .snow] {
            let weather = WeatherBundle(fetchedAt: now, timeZoneID: "UTC", temperature: 18,
                                        apparentTemperature: 18, kind: kind, isDay: true,
                                        humidity: 50, windSpeed: 2, windDirection: 0, pressure: 1013,
                                        uvIndex: nil, visibility: nil, sunrise: now, sunset: now,
                                        hours: [], days: [])
            let content = ZStack {
                SkyBackground(kind: kind, isDay: true, staticTime: 0)
                ScrollView {
                    CurrentHeaderView(placeName: "Sample City", isCurrentLocation: false,
                                      weather: weather, degrees: { "\(Int($0))°" }, collapseProgress: 0)
                        .padding(.top, 54)
                }
            }
            let host = UIHostingController(rootView: content)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(1200))
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "header-bright-\(kind.rawValue)"
            attachment.lifetime = .keepAlways
            add(attachment)
            window.isHidden = true
        }
    }

    func testInvalidSunTimesUseRecordedDayNightColors() throws {
        let now = Date()
        let yesterday = now.addingTimeInterval(-3 * 86_400)
        let examples: [(Date?, Date?)] = [
            (nil, nil),
            (yesterday, yesterday.addingTimeInterval(3_600)),
            (now.addingTimeInterval(3_600), now.addingTimeInterval(-3_600))
        ]
        for isDay in [true, false] {
            var expected: Data?
            for (index, times) in examples.enumerated() {
                let view = SkyBackground(kind: .clear, isDay: isDay, sunrise: times.0, sunset: times.1,
                                         timeZone: TimeZone(secondsFromGMT: 0)!, staticTime: 0)
                    .frame(width: 200, height: 300)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 1
                let image = try XCTUnwrap(renderer.uiImage)
                let data = try XCTUnwrap(image.pngData())
                if let expected { XCTAssertEqual(data, expected) } else { expected = data }
                let attachment = XCTAttachment(image: image)
                attachment.name = "background-\(isDay ? "day" : "night")-\(index)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    func testPrismLakeHeaderFromSunriseToDaylight() throws {
        let rise = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-01T21:45:00Z"))
        let day = DayForecast(id: 0, date: rise, kind: .clear, tempMax: 8, tempMin: -2,
                              precipitationProbability: 10)
        for (name, minutes) in [("sunrise", 0), ("transition", 37.5), ("daylight", 60)] {
            let now = rise.addingTimeInterval(minutes * 60)
            let weather = WeatherBundle(fetchedAt: now, timeZoneID: "Asia/Tokyo", temperature: 2,
                                        apparentTemperature: 1, kind: .clear, isDay: true, humidity: 55,
                                        windSpeed: 2, windDirection: 0, pressure: 1013, uvIndex: nil,
                                        visibility: nil, sunrise: rise, sunset: rise.addingTimeInterval(10 * 3600),
                                        hours: [], days: [day])
            let season = SeasonalContext.live(now: now)
            XCTAssertEqual(season.winterOrbScene(for: weather), .lake)
            let header = CurrentHeaderView(placeName: "上越市", isCurrentLocation: false, weather: weather,
                                           degrees: { "\(Int($0))°" }, collapseProgress: 0, now: now)
                .environment(\.seasonalContext, season)
                .environment(\.locale, Locale(identifier: "ja_JP"))
                .frame(width: 375)
                .padding(.vertical, 16)
                .background(WinterSky(weather: weather))
            let renderer = ImageRenderer(content: header)
            renderer.scale = 2
            let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            attachment.name = "prism-lake-" + name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
