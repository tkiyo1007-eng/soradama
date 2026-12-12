import Foundation
import SwiftUI
import Testing
import UIKit
@testable import AuroraWeather

@MainActor
struct WeatherExperienceTests {

    @Test("保存済み天気は対象時刻の6時間境界で表示を終え、未来の異常値も表示しない")
    func cachedDisplayExpiresAtWeatherTimeBoundary() {
        let target = Date(timeIntervalSince1970: 1_800_000_000)
        let weather = WeatherBundle(fetchedAt: target, timeZoneID: "UTC", temperature: 12, apparentTemperature: 11, kind: .cloudy, isDay: true, humidity: 50, windSpeed: 3, windDirection: 180, pressure: 1013, uvIndex: nil, visibility: nil, sunrise: target, sunset: target, hours: [], days: [])
        let expiry = target.addingTimeInterval(WeatherSnapshotCache.maximumAge)
        #expect(weather.canDisplay(at: expiry.addingTimeInterval(-0.001)))
        #expect(!weather.canDisplay(at: expiry))
        #expect(!weather.canDisplay(at: expiry.addingTimeInterval(1)))
        #expect(!weather.canDisplay(at: target.addingTimeInterval(-3601)))
    }

    @Test("実際の毎分Timelineで日付境界を越えると予報とグラフが再描画される")
    func forecastTimelineUpdatesAcrossSyntheticMidnight() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 4)))
        let realStart = Date()
        let nextMinute = try #require(calendar.dateInterval(of: .minute, for: realStart)?.end)
        let offset = midnight.timeIntervalSince(nextMinute)
        let hours = (-1...2).enumerated().map { index, hour in
            HourForecast(id: index, date: midnight.addingTimeInterval(Double(hour) * 3600), temperature: 15 + Double(index), kind: .clear, isDay: true, precipitationProbability: 0)
        }
        let days = [-1, 0].enumerated().map { index, day in
            DayForecast(id: index, date: midnight.addingTimeInterval(Double(day) * 86400), kind: .clear, tempMax: 20, tempMin: 10, precipitationProbability: 0)
        }
        let weather = WeatherBundle(fetchedAt: midnight.addingTimeInterval(-60), timeZoneID: "GMT", temperature: 15, apparentTemperature: 15, kind: .clear, isDay: true, humidity: 50, windSpeed: 2, windDirection: 0, pressure: 1013, uvIndex: nil, visibility: nil, sunrise: midnight, sunset: midnight, hours: hours, days: days)
        var observations: [(Date, [Int], [Int])] = []
        let content = TimelineView(.everyMinute) { context in
            let now = context.date.addingTimeInterval(offset)
            let shown = HourlyForecastCard.hoursForDisplay(hours, now: now, calendar: calendar).map(\.id)
            let _ = observations.append((now, shown, weather.upcomingDays(from: now).map(\.id)))
            ScrollView {
                VStack {
                    HourlyForecastCard(weather: weather, degrees: { "\(Int($0))°" }, now: now)
                    DailyForecastCard(weather: weather, degrees: { "\(Int($0))°" }, now: now)
                    TemperatureChartCard(weather: weather, units: .celsius, now: now)
                    DetailsGrid(weather: weather, degrees: { "\(Int($0))°" }, now: now)
                }
            }
        }.environment(\.colorScheme, .dark)
        let host = UIHostingController(rootView: content)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        #expect(observations.contains { $0.0 < midnight && $0.1.first == 0 && $0.2 == [0, 1] })
        while Date() < nextMinute.addingTimeInterval(3), !observations.contains(where: { $0.0 >= midnight }) {
            try await Task.sleep(for: .milliseconds(250))
        }
        #expect(observations.contains { $0.0 >= midnight && $0.1.first == 1 && $0.2 == [1] })
    }

    @Test("気温グラフは欠測した時間をつながない")
    func temperatureChartSeparatesMissingHours() {
        let base = Date(timeIntervalSince1970: 1_000)
        let times = [0, 3600, 10800, 14400, 21600].map { base.addingTimeInterval(Double($0)) }
        #expect(TemperatureChartCard.segmentIDs(for: times) == [0, 0, 1, 1, 2])
        #expect(TemperatureChartCard.segmentIDs(for: []) == [])
        #expect(TemperatureChartCard.segmentIDs(for: [base]) == [0])
    }

    @Test("気温グラフの目盛りは地点の実際の予報時刻を使う")
    func temperatureChartAxisUsesForecastDates() {
        let start = Date(timeIntervalSince1970: 1_800_000_900)
        let dates = [0, 3600, 7200, 18000, 21600].map { start.addingTimeInterval(Double($0)) }
        #expect(TemperatureChartCard.axisDates(for: dates, minimumInterval: 3600) == dates)
        #expect(TemperatureChartCard.axisDates(for: dates, minimumInterval: 7200) == [dates[0], dates[2], dates[3]])
        #expect(TemperatureChartCard.axisDates(for: [], minimumInterval: 3600).isEmpty)
    }

    @Test("表示不能な気温を除いても欠測区間をつながない")
    func invalidSavedTemperatureCreatesChartGap() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let temperatures = [10.0, 1e100, 12.0]
        let hours = temperatures.enumerated().map { index, temperature in
            HourForecast(id: index, date: base.addingTimeInterval(Double(index) * 3600),
                         temperature: temperature, kind: .clear, isDay: true,
                         precipitationProbability: nil)
        }
        for units in [UnitSystem.celsius, .fahrenheit] {
            let points = TemperatureChartCard.pointsForDisplay(hours, units: units, now: base, timeZone: .gmt)
            #expect(points.map(\.date) == [base, base.addingTimeInterval(7200)])
            #expect(TemperatureChartCard.segmentIDs(for: points.map(\.date)) == [0, 1])
            #expect(points.map(\.value) == [units.convert(10), units.convert(12)])
        }
    }
    @Test("保存済み天気の取得日時は地点の年・月・日を含む")
    func fetchedAtLabelIncludesLocalCalendarDate() throws {
        // UTCでは前年の12月31日、東京では翌年の1月1日になる取得時刻。
        let date = try #require(ISO8601DateFormatter().date(from: "2025-12-31T15:05:00Z"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let utc = try #require(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "ja_JP")

        let tokyoLabel = OfflineBanner.fetchedAtLabel(date, timeZone: tokyo, locale: locale)
        let utcLabel = OfflineBanner.fetchedAtLabel(date, timeZone: utc, locale: locale)

        #expect(tokyoLabel.contains("2026年1月1日"))
        #expect(tokyoLabel.contains("0:05"))
        #expect(utcLabel.contains("2025年12月31日"))
        #expect(utcLabel.contains("15:05"))
        #expect(tokyoLabel != utcLabel)
    }

    @Test("英語の取得日時も端末ではなく地点のタイムゾーンで日付を表示する")
    func fetchedAtLabelUsesPlaceTimeZoneInEnglish() throws {
        // UTCでは1月1日、ロサンゼルスではまだ前年の12月31日。
        let date = try #require(ISO8601DateFormatter().date(from: "2026-01-01T00:05:00Z"))
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let utc = try #require(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_US")

        let localLabel = OfflineBanner.fetchedAtLabel(date, timeZone: losAngeles, locale: locale)
        let utcLabel = OfflineBanner.fetchedAtLabel(date, timeZone: utc, locale: locale)

        #expect(localLabel.contains("Dec 31, 2025"))
        #expect(localLabel.contains("4:05"))
        #expect(localLabel.contains("PM"))
        #expect(utcLabel.contains("Jan 1, 2026"))
        #expect(utcLabel.contains("12:05"))
        #expect(utcLabel.contains("AM"))
        #expect(localLabel != utcLabel)
    }

    /// SORADAMA_RENDER_EXPERIENCE に出力フォルダを指定したときだけ描画する。
    /// 日英は xcodebuild の -testLanguage / -testRegion で別々に実行する。
    /// 保存データや通信に触れず、実際のコンポーネントに固定の表示値を渡す。
    /// これは静止画のレイアウト確認用で、スクロール・再試行の操作検証ではない。
    @Test("初期コレクションと取得失敗の表示を描画する（指定時のみ）")
    func renderWeatherExperience() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SORADAMA_RENDER_EXPERIENCE"],
              !folder.isEmpty else { return }

        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let language = Locale.current.language.languageCode?.identifier ?? "xx"
        let fetchedAt = try #require(ISO8601DateFormatter().date(from: "2026-10-16T14:05:00Z"))
        let timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let message = URLError(.notConnectedToInternet).soradamaMessage
        let orb = DailyOrb(
            dateKey: "2026-10-17", kind: .partlyCloudy, tempMax: 20, tempMin: 14,
            humidity: 60, precipProbability: 20, placeName: "", timeOfDay: .day
        )

        for dynamicTypeSize in [DynamicTypeSize.large, .accessibility5] {
            let textSize = dynamicTypeSize == .large ? "standard" : "ax5"
            let prefix = "\(language)-\(textSize)"

            for isLoading in [false, true] {
                let phase = isLoading ? "retrying" : "ready"
                try await write(
                    ScrollView {
                        OfflineBanner(
                            fetchedAt: fetchedAt, timeZone: timeZone,
                            message: message, isLoading: isLoading, retry: {}
                        )
                    }
                    .frame(height: 804),
                    dynamicTypeSize: dynamicTypeSize,
                    captureAllScrollPages: dynamicTypeSize == .accessibility5,
                    to: directory.appendingPathComponent("\(prefix)-saved-weather-\(phase).png")
                )
                try await write(
                    ErrorStateView(message: message, isLoading: isLoading, retry: {})
                        .frame(height: 760),
                    dynamicTypeSize: dynamicTypeSize,
                    captureScrolled: dynamicTypeSize == .accessibility5,
                    to: directory.appendingPathComponent("\(prefix)-no-cache-\(phase).png")
                )
            }

            for orbCount in [0, 1, 3] {
                try await write(
                    ScrollView {
                        OrbRecordingGuide(orbCount: orbCount, returnToWeather: {})
                    }
                    .frame(height: 804),
                    dynamicTypeSize: dynamicTypeSize,
                    captureAllScrollPages: orbCount == 0 && dynamicTypeSize == .accessibility5,
                    to: directory.appendingPathComponent("\(prefix)-guide-\(orbCount).png")
                )
            }

            for recordedCount in [1, 30] {
                let phase = recordedCount == 1 ? "first" : "resumed"
                try await write(
                    ScrollView {
                        TodayOrbCard(
                            orb: orb, streak: 1, recordedCount: recordedCount,
                            isExpanded: true, action: {}
                        )
                    }
                    .frame(height: 804),
                    dynamicTypeSize: dynamicTypeSize,
                    captureAllScrollPages: dynamicTypeSize == .accessibility5,
                    to: directory.appendingPathComponent("\(prefix)-today-orb-\(phase).png")
                )
            }
        }
    }

    /// 合成値のみ。保存先・位置情報・ネットワークに触れず、実際のViewを描画する。
    @Test("晴れと予報由来の空玉、時間帯の説明を日英で描画する（指定時のみ）")
    func renderForecastClarity() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SORADAMA_RENDER_CLARITY"], !folder.isEmpty else { return }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let now = Date()
        let start = try #require(calendar.dateInterval(of: .hour, for: now)?.start)
        let hours = (0...24).map { index in
            HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600),
                         temperature: 8, kind: .clear, isDay: false,
                         precipitationProbability: index == 0 ? 53 : (index == 1 ? 40 : 24))
        }
        let today = DayForecast(id: 0, date: calendar.startOfDay(for: now), kind: .drizzle,
                                tempMax: 13, tempMin: 4, precipitationProbability: 73)
        let weather = WeatherBundle(fetchedAt: start, timeZoneID: zone.identifier,
                                    temperature: 8, apparentTemperature: 8, kind: .clear, isDay: false,
                                    humidity: 70, windSpeed: 1, windDirection: 0, pressure: 1013,
                                    uvIndex: nil, visibility: nil, sunrise: now, sunset: now,
                                    hours: hours, days: [today])
        let orb = DailyOrb(dateKey: DailyOrb.key(for: now), kind: .drizzle, tempMax: 13, tempMin: 4,
                           humidity: 70, precipProbability: 73, placeName: "Synthetic QA", timeOfDay: .night)
        let language = Locale.current.language.languageCode?.identifier ?? "xx"
        for size in [DynamicTypeSize.large, .accessibility5] {
            let prefix = "\(language)-\(size == .large ? "standard" : "ax5")"
            try await write(
                ScrollView {
                    VStack(spacing: 16) {
                        CurrentHeaderView(placeName: "Synthetic QA", isCurrentLocation: false, weather: weather,
                                          degrees: { "\(Int($0))°" }, collapseProgress: 0)
                        TodayOrbCard(orb: orb, streak: 1, recordedCount: 1, isExpanded: true, action: {})
                    }
                }.frame(height: 804),
                dynamicTypeSize: size, captureAllScrollPages: true,
                to: directory.appendingPathComponent("\(prefix)-current-and-orb.png")
            )
            try await write(
                ScrollView { HourlyForecastCard(weather: weather, degrees: { "\(Int($0))°" }) }.frame(height: 804),
                dynamicTypeSize: size, captureAllScrollPages: true,
                to: directory.appendingPathComponent("\(prefix)-hourly.png")
            )
            try await write(
                ScrollView {
                    VStack(spacing: 16) {
                        GlassCard(title: "傘指数", systemImage: "umbrella") { UmbrellaIndexView(probability: 70) }
                        GlassCard(title: "洗濯指数", systemImage: "tshirt") {
                            LaundryIndexView(humidity: 70, windSpeed: 1, precipProbability: 70)
                        }
                    }.frame(width: size == .large ? 176 : 330)
                }.frame(height: 804),
                dynamicTypeSize: size, captureAllScrollPages: true,
                to: directory.appendingPathComponent("\(prefix)-advice.png")
            )
        }
    }

    /// 実画面と同じ UIHostingController + drawHierarchy で素材を描画する。
    /// ウィンドウは実寸に固定し、長い初回ガイドは重なりのある分割画像で全文を確認する。
    private func write(
        _ content: some View,
        dynamicTypeSize: DynamicTypeSize,
        captureScrolled: Bool = false,
        captureAllScrollPages: Bool = false,
        to output: URL
    ) async throws {
        let width: CGFloat = 390
        let root = VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        }
        .frame(width: width, height: 844, alignment: .top)
        .environment(\.dynamicTypeSize, dynamicTypeSize)
        .transaction { $0.disablesAnimations = true }
        .environment(\.locale, Locale.current)
        .preferredColorScheme(.dark)

        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = UIColor(red: 0.06, green: 0.08, blue: 0.18, alpha: 1)
        let bounds = CGRect(x: 0, y: 0, width: width, height: 844)
        let window = UIWindow(frame: bounds)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()

        // ヘッダーの0.9秒カウントアップ後の値を撮影する。
        try await Task.sleep(for: .milliseconds(1100))

        try capture(host.view, bounds: bounds, to: output)

        if captureScrolled || captureAllScrollPages {
            let scrollView = try #require(firstScrollView(in: host.view))
            let minimumOffset = -scrollView.adjustedContentInset.top
            let maximumOffset = scrollView.contentSize.height - scrollView.bounds.height
                + scrollView.adjustedContentInset.bottom
            // エラー画面は下端到達を必須とする。外側ScrollViewは全体が収まれば初期画像で完結する。
            if captureScrolled {
                try #require(maximumOffset > minimumOffset + 1)
            } else if maximumOffset <= minimumOffset + 1 {
                return
            }
            var offsets: [CGFloat] = []
            if captureAllScrollPages {
                let step = scrollView.bounds.height * 0.8
                try #require(step.isFinite && step > 0)
                var next = minimumOffset + step
                while next < maximumOffset - 1 {
                    offsets.append(next)
                    next += step
                }
            }
            offsets.append(maximumOffset)

            for (index, offset) in offsets.enumerated() {
                scrollView.setContentOffset(
                    CGPoint(x: scrollView.contentOffset.x, y: offset), animated: false
                )
                host.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                #expect(abs(scrollView.contentOffset.y - offset) < 1)
                let suffix: String
                if captureAllScrollPages {
                    suffix = "page\(index + 2)" + (index == offsets.count - 1 ? "-bottom" : "")
                } else {
                    suffix = "scrolled"
                }
                let scrolledOutput = output.deletingLastPathComponent().appendingPathComponent(
                    "\(output.deletingPathExtension().lastPathComponent)-\(suffix).png"
                )
                try capture(host.view, bounds: bounds, to: scrolledOutput)
            }
        }
    }

    /// UIKit の公開階層だけをたどる。SwiftUI内部の型名や非公開APIには依存しない。
    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView { return scrollView }
        for subview in view.subviews {
            if let scrollView = firstScrollView(in: subview) { return scrollView }
        }
        return nil
    }

    private func capture(_ view: UIView, bounds: CGRect, to output: URL) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        var didDraw = false
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            didDraw = view.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        try #require(didDraw)
        let data = try #require(image.pngData())
        try data.write(to: output)
    }
}
