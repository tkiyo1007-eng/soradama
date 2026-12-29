import SwiftUI

@main
struct AuroraWeatherApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-SoradamaQAWeatherFailure") || ProcessInfo.processInfo.arguments.contains("-SoradamaQAPresentation") || ProcessInfo.processInfo.arguments.contains("-SoradamaQAOnboarding") { return }
        #endif
        // バックグラウンド更新の受け口を登録する(起動時に一度だけ)
        BackgroundRefresh.register()
        // App GroupだけではiPhoneとWatchの端末間同期はできないため、
        // WatchConnectivityを起動して最新のホーム地点と単位を渡す。
        PhoneWatchSyncService.shared.activate()
        PhoneWatchSyncService.shared.sync(
            place: SharedStore.lastPlace(),
            units: SharedStore.units()
        )
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-SoradamaQAOnboarding") {
                    OnboardingQAPreview()
                } else if ProcessInfo.processInfo.arguments.contains("-SoradamaQARadarRecovery") {
                    RadarRecoveryQAPreview()
                } else if ProcessInfo.processInfo.arguments.contains("-SoradamaQARadarArtwork") {
                    RadarArtworkQAPreview()
                } else if ProcessInfo.processInfo.arguments.contains("-SoradamaQAWeatherArtwork") {
                    WeatherArtworkQAPreview()
                } else if ProcessInfo.processInfo.arguments.contains("-SoradamaQACollectionArtwork") {
                    CollectionArtworkQAPreview()
                } else if ProcessInfo.processInfo.arguments.contains("-SoradamaQAPresentation") {
                    if let scene = UserDefaults.standard.string(forKey: "SoradamaQAOrbStage") {
                        OrbStagePreview(storm: scene == "storm")
                    } else {
                        WeatherPresentationQAPreview()
                    }
                } else if ProcessInfo.processInfo.arguments.contains("-SoradamaQAWeatherFailure") {
                    if ProcessInfo.processInfo.arguments.contains("-SoradamaQAIntegratedRecovery") {
                        WeatherRecoveryQAPreview()
                    } else {
                        WeatherFailureQAPreview()
                    }
                } else {
                    ContentView()
                }
                #else
                ContentView()
                #endif
            }.preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, phase in
            // 背面に回るたびに次回の更新を予約し直す
            if phase == .background {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-SoradamaQAWeatherFailure") || ProcessInfo.processInfo.arguments.contains("-SoradamaQAPresentation") || ProcessInfo.processInfo.arguments.contains("-SoradamaQAOnboarding") { return }
                #endif
                BackgroundRefresh.schedule()
            }
        }
    }
}

#if DEBUG
@MainActor
private final class RadarRecoveryQALoader {
    private var count = 0
    func fetch() async throws -> RadarService.Frames {
        count += 1
        if count == 1 || count == 3 { throw URLError(.notConnectedToInternet) }
        let frame = RadarFrame(baseTime: "20261111000000", validTime: "20261111000000", isForecast: false)
        if count == 2 {
            if ProcessInfo.processInfo.arguments.contains("-SoradamaQARadarForecastOnly") {
                let forecast = RadarFrame(baseTime: "20261111000000", validTime: "20261111001000", isForecast: true)
                return RadarService.Frames(items: [forecast], missingObservation: true, missingForecast: false)
            }
            return RadarService.Frames(items: [frame], missingObservation: false, missingForecast: true)
        }
        let forecast = RadarFrame(baseTime: "20261111000000", validTime: "20261111001000", isForecast: true)
        return RadarService.Frames(items: [frame, forecast], missingObservation: false, missingForecast: false)
    }
}

private struct RadarRecoveryQAPreview: View {
    @State private var loader = RadarRecoveryQALoader()
    var body: some View {
        RadarSheet(place: SavedPlace(name: "North Shore Weather Observatory", detail: "", latitude: 37.1, longitude: 138.2),
                   timeZone: TimeZone(identifier: "Asia/Tokyo")!, fetchFrames: { try await loader.fetch() })
    }
}

private struct OrbStagePreview: View {
    var storm: Bool
    @Environment(\.locale) private var locale

    var body: some View {
        let orb = DailyOrb(dateKey: storm ? "2026-08-12" : "2026-09-22",
                           kind: storm ? .thunderstorm : .clear,
                           tempMax: storm ? 30 : 24, tempMin: storm ? 25 : 18, humidity: 70,
                           precipProbability: storm ? 80 : 10,
                           placeName: locale.language.languageCode?.identifier == "ja" ? "上越市" : "Joetsu",
                           isMilestone: storm, timeOfDay: storm ? .night : .dusk)
        if ProcessInfo.processInfo.arguments.contains("-SoradamaQAOrbDetail") {
            OrbCollectionView(initialSelectedOrb: orb, store: OrbStore(qaLegacyOrb: orb),
                              guideDefaults: UserDefaults(suiteName: "soradama.stage.qa"), isolatedUnits: .celsius,
                              checksWidgetInstallation: false, initialMonth: orb.date ?? .now)
        } else {
            GeometryReader { proxy in
                OrbDisplayStage(orb: orb, size: proxy.size.width * 0.73, decoration: nil)
                    .frame(maxHeight: .infinity)
            }
            .ignoresSafeArea()
            .statusBarHidden()
        }
    }
}

private struct CollectionArtworkQAPreview: View {
    @State private var store: OrbStore
    @Environment(\.locale) private var locale
    private let month: Date
    private let guideDefaults: UserDefaults

    init() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!
        let store = OrbStore(stores: [])
        let kinds: [WeatherKind] = [.clear, .partlyCloudy, .cloudy, .rain, .clear]
        for index in 0..<31 where ![2, 11, 22].contains(index) {
            let day = calendar.date(byAdding: .day, value: index, to: start)!
            let daylight = index % 4 != 0
            let now = day.addingTimeInterval(TimeInterval((daylight ? 12 : 20) * 3600))
            let kind = kinds[index % kinds.count]
            let forecast = DayForecast(id: index, date: day, kind: kind, tempMax: 21, tempMin: 12, precipitationProbability: 20)
            let weather = WeatherBundle(fetchedAt: now, timeZoneID: calendar.timeZone.identifier, temperature: 16,
                                        apparentTemperature: 15, kind: kind, isDay: daylight, humidity: 60,
                                        windSpeed: 2, windDirection: 180, pressure: 1013, uvIndex: nil,
                                        visibility: nil, sunrise: day.addingTimeInterval(6 * 3600),
                                        sunset: day.addingTimeInterval(17 * 3600), hours: [], days: [forecast])
            _ = store.recordToday(from: weather, placeName: "見本", latitude: 37, now: now)
        }
        _store = State(initialValue: store)
        month = start
        guideDefaults = UserDefaults(suiteName: "soradama.artwork.\(UUID().uuidString)")!
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.03, green: 0.06, blue: 0.18), Color(red: 0.17, green: 0.13, blue: 0.38)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 0) {
                    VStack(spacing: geometry.size.width * 0.01) {
                        Text(verbatim: locale.language.languageCode?.identifier == "ja" ? "毎日の空が" : "Your daily skies").foregroundStyle(.white)
                        Text(verbatim: locale.language.languageCode?.identifier == "ja" ? "ひと月の思い出に" : "A month to remember").foregroundStyle(Color(red: 0.66, green: 0.83, blue: 1))
                    }
                    .font(.system(size: geometry.size.width * 0.08, weight: .bold))
                    .padding(.top, geometry.size.height * 0.035)
                    Text(verbatim: locale.language.languageCode?.identifier == "ja" ? "画面はイメージです" : "Sample screen")
                        .font(.system(size: geometry.size.width * 0.025, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.top, geometry.size.height * 0.045)
                    Spacer(minLength: 0)
                    OrbCollectionView(store: store, guideDefaults: guideDefaults, isolatedUnits: .celsius,
                                      checksWidgetInstallation: false, initialMonth: month)
                        .frame(width: geometry.size.width, height: geometry.size.height * 0.73 / 0.70)
                        .scaleEffect(0.70)
                        .frame(width: geometry.size.width * 0.70, height: geometry.size.height * 0.73)
                        .clipShape(RoundedRectangle(cornerRadius: geometry.size.width * 0.045))
                        .overlay(RoundedRectangle(cornerRadius: geometry.size.width * 0.045).stroke(Color.black.opacity(0.9), lineWidth: 4))
                        .padding(.bottom, geometry.size.height * 0.01)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea()
        }
        .statusBarHidden()
    }
}

private struct WeatherArtworkQAPreview: View {
    @Environment(\.locale) private var locale
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.03, green: 0.06, blue: 0.18), Color(red: 0.17, green: 0.13, blue: 0.38)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 0) {
                    VStack(spacing: geometry.size.width * 0.01) {
                        Text(verbatim: locale.language.languageCode?.identifier == "ja" ? "天気も雨も" : "Weather and rain").foregroundStyle(.white)
                        Text(verbatim: locale.language.languageCode?.identifier == "ja" ? "ひと目でわかる" : "at a glance").foregroundStyle(Color(red: 0.66, green: 0.83, blue: 1))
                    }
                    .font(.system(size: geometry.size.width * 0.08, weight: .bold))
                    .padding(.top, geometry.size.height * 0.035)
                    Text(verbatim: locale.language.languageCode?.identifier == "ja" ? "画面はイメージです" : "Sample screen")
                        .font(.system(size: geometry.size.width * 0.025, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.top, geometry.size.height * 0.045)
                    Spacer(minLength: 0)
                    WeatherPresentationQAPreview()
                        .frame(width: geometry.size.width * 0.75 / 0.9, height: geometry.size.height * 0.78 / 0.9)
                        .scaleEffect(0.9, anchor: .topLeading)
                        .frame(width: geometry.size.width * 0.75, height: geometry.size.height * 0.78, alignment: .topLeading)
                        .clipShape(RoundedRectangle(cornerRadius: geometry.size.width * 0.045))
                        .overlay(RoundedRectangle(cornerRadius: geometry.size.width * 0.045).stroke(Color.black.opacity(0.9), lineWidth: 4))
                        .padding(.bottom, geometry.size.height * 0.01)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .statusBarHidden()
    }
}

/// Store-artwork capture uses a fixed public test location, with no personal data.
private struct RadarArtworkQAPreview: View {
    @Environment(\.locale) private var locale
    private let place = SavedPlace(name: "上越市", detail: "", latitude: 37.1, longitude: 138.2)

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.03, green: 0.06, blue: 0.18), Color(red: 0.17, green: 0.13, blue: 0.38)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 0) {
                    VStack(spacing: geometry.size.width * 0.01) {
                        Text(verbatim: locale.language.languageCode?.identifier == "ja" ? "雨雲が近づいたら" : "Rain radar").foregroundStyle(.white)
                        Text(verbatim: locale.language.languageCode?.identifier == "ja" ? "地図でたしかめる" : "Japan & nearby areas").foregroundStyle(Color(red: 0.66, green: 0.83, blue: 1))
                    }
                    .font(.system(size: geometry.size.width * 0.08, weight: .bold))
                    .padding(.top, geometry.size.height * 0.035)
                    Text(verbatim: locale.language.languageCode?.identifier == "ja" ? "出典：気象庁 高解像度降水ナウキャスト（画像を加工）\njma.go.jp/bosai/nowc/" : "Source: JMA High-resolution Precipitation Nowcasts (images modified)\njma.go.jp/bosai/nowc/")
                        .font(.system(size: geometry.size.width * 0.025, weight: .medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.top, geometry.size.height * 0.045)
                    Spacer(minLength: 0)
                    RadarSheet(place: place, timeZone: TimeZone(identifier: "Asia/Tokyo")!, isDay: true)
                        .frame(width: geometry.size.width * 0.75, height: geometry.size.height * 0.73)
                        .clipShape(RoundedRectangle(cornerRadius: geometry.size.width * 0.045))
                        .overlay(RoundedRectangle(cornerRadius: geometry.size.width * 0.045).stroke(Color.black.opacity(0.9), lineWidth: 4))
                        .padding(.bottom, geometry.size.height * 0.01)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .ignoresSafeArea()
        }
        .statusBarHidden()
    }
}

/// Navigation-only fixture; tests do not select a city or request location.
private struct OnboardingQAPreview: View {
    @State private var model: WeatherViewModel

    init() {
        let place = SavedPlace(name: "QA", detail: "", latitude: 0, longitude: 0)
        let cache = WeatherCache(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("soradama-onboarding-\(UUID().uuidString).json"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WeatherPresentationBlockedProtocol.self]
        _model = State(initialValue: WeatherViewModel(qaPlace: place, service: WeatherService(session: URLSession(configuration: configuration)), cache: cache))
    }

    var body: some View { OnboardingView(viewModel: model, onFinish: {}) }
}

/// Synthetic presentation data lives only in memory and an unused temporary cache path.
private struct WeatherPresentationQAPreview: View {
    @State private var model: WeatherViewModel
    @State private var orbStore: OrbStore
    @State private var showsRevisedPeak = false
    private let rainPeakUpdates: (original: WeatherBundle, revised: WeatherBundle)?

    init() {
        let now = Date()
        let outsideRadar = ProcessInfo.processInfo.arguments.contains("-SoradamaQARadarOutsideCoverage")
        let zone = TimeZone(identifier: outsideRadar ? "Europe/Paris" : "Asia/Tokyo")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = calendar.startOfDay(for: now)
        let hour = calendar.dateInterval(of: .hour, for: now)!.start
        let nightSky = ProcessInfo.processInfo.arguments.contains("-SoradamaQANightSky")
        let noSunEvents = ProcessInfo.processInfo.arguments.contains("-SoradamaQANoSunEvents")
        let winterKind = UserDefaults.standard.string(forKey: "SoradamaQAWinterWeather").flatMap(WeatherKind.init(rawValue:))
        let uedaHumidity = UserDefaults.standard.string(forKey: "SoradamaQAUedaHumidity").flatMap(Double.init)
        let isDay = !nightSky && (winterKind != nil || (6..<18).contains(calendar.component(.hour, from: now)))
        let japanese = Locale.current.language.languageCode?.identifier == "ja"
        let name = uedaHumidity != nil ? (japanese ? "上田市" : "Ueda") : (outsideRadar ? "Paris" : (japanese ? "上越市" : "Joetsu"))
        let moving = ProcessInfo.processInfo.arguments.contains("-SoradamaQAForegroundLocation")
        let place = SavedPlace(name: name, detail: "", latitude: uedaHumidity != nil ? 36.4 : (outsideRadar ? 48.85 : 37.1),
                               longitude: outsideRadar ? 2.35 : 138.2, isCurrentLocation: moving)
        let missingHourlyTemperature = ProcessInfo.processInfo.arguments.contains("-SoradamaQAMissingHourlyTemperature")
        let missingRain = ProcessInfo.processInfo.arguments.contains("-SoradamaQAIncompleteRain")
        let zeroRain = ProcessInfo.processInfo.arguments.contains("-SoradamaQAZeroRain")
        let unknownDaylight = ProcessInfo.processInfo.arguments.contains("-SoradamaQAUnknownDaylight")
        let allUnknownDaylight = ProcessInfo.processInfo.arguments.contains("-SoradamaQAAllUnknownDaylight")
        let missingHour = ProcessInfo.processInfo.arguments.contains("-SoradamaQAMissingHour")
        let missingFirstHour = ProcessInfo.processInfo.arguments.contains("-SoradamaQAMissingFirstHour")
        let missingLastHour = ProcessInfo.processInfo.arguments.contains("-SoradamaQAMissingLastHour")
        let rainBoundaryQA = ProcessInfo.processInfo.arguments.contains("-SoradamaQARainBoundary")
        let updateRainPeak = ProcessInfo.processInfo.arguments.contains("-SoradamaQAReplaceRainPeak")
        let latePeakQA = updateRainPeak || ProcessInfo.processInfo.arguments.contains("-SoradamaQALateRainPeak")
        let nextMinute = calendar.dateInterval(of: .minute, for: now)!.end
        let rainEnds = nextMinute.timeIntervalSince(now) < 20 ? nextMinute.addingTimeInterval(60) : nextMinute
        // Keep the peak distinct from both transitions so a tap tests the intended column.
        let rainChanges = ProcessInfo.processInfo.arguments.contains("-SoradamaQARainChanges")
        func rainy(_ index: Int) -> Bool {
            if winterKind == .rain { return (0...2).contains(index) || (6...9).contains(index) }
            return (2...4).contains(index)
        }
        let outing = ProcessInfo.processInfo.arguments.contains("-SoradamaQAOuting")
        let lastHour = outing ? 27 : (winterKind == nil ? 24 : 32)
        let hours = (0...lastHour).filter { !(missingHour && $0 == 2) && !(missingFirstHour && $0 == 0) && !(missingLastHour && $0 == 23) }.map { index in
            let date = (rainBoundaryQA ? rainEnds : hour).addingTimeInterval(Double(index) * 3600)
            let hourOfDay = calendar.component(.hour, from: date)
            let temperature = outing ? (hourOfDay == 8 ? 9.0 : hourOfDay == 12 ? 20.0 : hourOfDay == 18 ? 10.0 : 15.0)
                : (winterKind == nil ? 15 + Double(index % 5) : Double(abs(hourOfDay - 6)) - 4)
            // A 2-hour peak starting eight columns offscreen, including on small phones.
            let sampleProbability = latePeakQA ? ([9, 10].contains(index) ? 70.0 : 10.0) : Double(10 + index % 4 * 10)
            let kind: WeatherKind = outing ? (hourOfDay == 18 ? .rain : .clear) : rainChanges ? (rainy(index) ? .rain : .cloudy) : (winterKind ?? .partlyCloudy)
            let peakIndex = winterKind == .rain ? 8 : 4
            let delayed = ProcessInfo.processInfo.arguments.contains("-SoradamaQALaterProbability")
            let chance = outing ? (hourOfDay == 19 ? 80.0 : 10.0) : delayed && index == 3 ? 40.0 : rainChanges ? (index == peakIndex ? 80.0 : (rainy(index - 1) ? 60 : 10)) : sampleProbability
            return HourForecast(id: index, date: date,
                         temperature: missingHourlyTemperature && index == 1 ? 1e100 : temperature, kind: kind,
                         isDay: outing ? (6..<18).contains(hourOfDay) : isDay, precipitationProbability: missingRain ? nil : (zeroRain ? 0 : (rainBoundaryQA ? (index == 0 ? 80 : 0) : chance)),
                         daylightKnown: !(allUnknownDaylight || (unknownDaylight && index == 1)),
                         precipitationMM: rainChanges ? (index == peakIndex ? 21 : (rainy(index - 1) ? 1.5 : 0)) : nil)
        }
        let partialDaily = ProcessInfo.processInfo.arguments.contains("-SoradamaQAPartialDaily")
        let emptyDaily = ProcessInfo.processInfo.arguments.contains("-SoradamaQAEmptyDaily")
        let clearDayProbabilities: [Double?] = ProcessInfo.processInfo.arguments.contains("-SoradamaQADailyPrecipitation") ? [90, 0, nil, 100] : []
        var days = (0..<(emptyDaily ? 0 : (partialDaily ? 11 : 10))).filter { !(partialDaily && $0 == 3) }.compactMap { index -> DayForecast? in
            guard let date = calendar.date(byAdding: .day, value: index, to: day) else { return nil }
            if clearDayProbabilities.indices.contains(index) {
                return DayForecast(id: index, date: date, kind: .clear, tempMax: 20, tempMin: 11,
                                   precipitationProbability: clearDayProbabilities[index])
            }
            return DayForecast(id: index, date: date, kind: winterKind ?? .partlyCloudy,
                               tempMax: winterKind == nil ? 20 : 7, tempMin: winterKind == nil ? 11 : -4, precipitationProbability: 20)
        }
        let dailyRain = ProcessInfo.processInfo.arguments.contains("-SoradamaQADailyRain")
        if dailyRain {
            days = DailyRainFixture.days(start: day, calendar: calendar)
        }
        if ProcessInfo.processInfo.arguments.contains("-SoradamaQACompareHigh"),
           let today = days.first, let yesterday = calendar.date(byAdding: .day, value: -1, to: day) {
            days.insert(DayForecast(id: -1, date: yesterday, kind: .clear, tempMax: today.tempMax + 5,
                                    tempMin: today.tempMin, precipitationProbability: nil), at: 0)
        }
        func sampleWeather(days: [DayForecast], replacingHours: [HourForecast]? = nil) -> WeatherBundle {
            WeatherBundle(fetchedAt: now, timeZoneID: zone.identifier, temperature: dailyRain ? 7 : (winterKind == nil ? 16 : (isDay ? 3 : -1)),
                          apparentTemperature: winterKind == nil ? 15 : 0, kind: winterKind ?? .partlyCloudy, isDay: isDay,
                          humidity: ProcessInfo.processInfo.arguments.contains("-SoradamaQAInvalidOrbHumidity") ? 101 : 60,
                          windSpeed: 2, windDirection: 180,
                          pressure: ProcessInfo.processInfo.arguments.contains("-SoradamaQAInvalidPressure") ? 1e100 : 1013,
                          uvIndex: nil, visibility: ProcessInfo.processInfo.arguments.contains("-SoradamaQAVisibility") ? 10_000 : nil,
                          sunrise: day.addingTimeInterval(6 * 3600),
                          sunset: day.addingTimeInterval((nightSky || noSunEvents ? 6 : 17) * 3600), hours: replacingHours ?? hours, days: days,
                          rainIntensity: .init(code: UserDefaults.standard.integer(forKey: "SoradamaQARainCode")))
        }
        let weather: WeatherBundle
        if let uedaHumidity {
            // 12月20日10:45の上田市の予報は1℃・湿度78%・降水量0.03mm・コード51。
            // 時刻はテスト実行時に合わせ、時間別と日別は動作確認用の値を使う。
            let current = ForecastResponse.Current(time: now.timeIntervalSince1970, temperature: 1, humidity: uedaHumidity,
                apparentTemperature: 0, isDay: isDay ? 1 : 0, precipitation: 0.03, weatherCode: 51,
                windSpeed: 2, windDirection: 180, pressure: 1013, uvIndex: nil)
            let hourly = ForecastResponse.Hourly(time: hours.map { $0.date.timeIntervalSince1970 },
                temperature: hours.map { min(3, max(-2, $0.temperature)) },
                weatherCode: hours.map { $0.id < 3 ? 51 : 3 },
                precipitationProbability: hours.map { $0.id < 3 ? 70 : 20 }, uvIndex: nil, visibility: nil)
            let daily = ForecastResponse.Daily(time: days.map { $0.date.timeIntervalSince1970 },
                weatherCode: days.map { $0.id == 0 ? 51 : 3 }, temperatureMax: days.map { _ in 3 },
                temperatureMin: days.map { _ in -2 }, sunrise: days.map { $0.date.timeIntervalSince1970 + 6 * 3600 },
                sunset: days.map { $0.date.timeIntervalSince1970 + 17 * 3600 }, precipitationProbabilityMax: nil)
            let response = ForecastResponse(latitude: place.latitude, longitude: place.longitude, timezone: zone.identifier,
                utcOffsetSeconds: zone.secondsFromGMT(for: now), current: current, hourly: hourly, daily: daily)
            do {
                weather = try WeatherService.bundle(from: response)
            } catch {
                preconditionFailure("Invalid Ueda QA response: \(error)")
            }
        } else {
            weather = sampleWeather(days: days)
        }
        if updateRainPeak {
            let revised = hours.map { hour in
                HourForecast(id: hour.id, date: hour.date, temperature: hour.temperature, kind: hour.kind, isDay: hour.isDay,
                             precipitationProbability: (7...8).contains(hour.id) ? 85 : 10, daylightKnown: hour.daylightKnown)
            }
            rainPeakUpdates = (weather, sampleWeather(days: days, replacingHours: revised))
        } else {
            rainPeakUpdates = nil
        }
        let store: OrbStore
        if ProcessInfo.processInfo.arguments.contains("-SoradamaQAInvalidOrbHumidity") {
            let legacy = DailyOrb(dateKey: DailyOrb.key(for: now), kind: weather.kind, tempMax: 20,
                                  tempMin: 11, humidity: 101, precipProbability: 20, placeName: name)
            store = OrbStore(qaLegacyOrb: legacy)
        } else {
            store = OrbStore(stores: [])
        }
        var waiting: OrbWaitingPresentation?
        if !ProcessInfo.processInfo.arguments.contains("-SoradamaQAEmptyCollection") {
            if ProcessInfo.processInfo.arguments.contains("-SoradamaQAOrbHistory") {
                // Use device days for the collection and place days for each daily forecast.
                for offset in (1...18).reversed() where offset != 6 && offset != 13 {
                    let localDay = Calendar.current.date(byAdding: .day, value: -offset, to: now)!
                    let day = calendar.startOfDay(for: localDay)
                    let kind: WeatherKind = [.partlyCloudy, .clear, .rain, .snow, .thunderstorm][offset % 5]
                    let recorded = calendar.date(bySettingHour: [10, 17, 15, 8, 21][offset % 5],
                                                 minute: 0, second: 0, of: day)!
                    let time = Calendar.current.isDate(recorded, inSameDayAs: localDay) ? recorded : localDay
                    let forecast = DayForecast(id: -offset, date: day, kind: kind, tempMax: 14, tempMin: 7,
                                               precipitationProbability: offset % 5 > 1 ? 80 : 10)
                    let snapshot = WeatherBundle(fetchedAt: time, timeZoneID: zone.identifier, temperature: 12,
                        apparentTemperature: 10, kind: kind, isDay: offset % 5 != 4, humidity: 65,
                        windSpeed: 2, windDirection: 180, pressure: 1013, uvIndex: nil, visibility: nil,
                        sunrise: day.addingTimeInterval(21600), sunset: day.addingTimeInterval(61200),
                        hours: [], days: [forecast])
                    _ = store.recordToday(from: snapshot, placeName: name, latitude: place.latitude, now: time)
                }
            }
            if emptyDaily && ProcessInfo.processInfo.arguments.contains("-SoradamaQAExistingOrb") {
                let today = DayForecast(id: 0, date: day, kind: .cloudy, tempMax: 21, tempMin: 10, precipitationProbability: 0)
                _ = store.recordToday(from: sampleWeather(days: [today]), placeName: name, latitude: place.latitude, now: now)
            }
            let outcome = store.recordToday(from: weather, placeName: name, latitude: place.latitude, now: now)
            if emptyDaily { waiting = OrbRecordingFeedback(outcome: outcome, streakRemindersEnabled: false).waiting }
        }
        let cache = WeatherCache(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("soradama-presentation-\(UUID().uuidString).json"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = moving ? [WeatherRecoveryQAProtocol.self] : [WeatherPresentationBlockedProtocol.self]
        let service = WeatherService(session: URLSession(configuration: configuration))
        let freePreview = ProcessInfo.processInfo.arguments.contains("-SoradamaQAFree")
        let cities = freePreview ? [
            SavedPlace(name: japanese ? "長野市" : "Nagano", detail: "", latitude: 36.6, longitude: 138.2),
            SavedPlace(name: japanese ? "松本市" : "Matsumoto", detail: "", latitude: 36.2, longitude: 138.0)
        ] : []
        let model = WeatherViewModel(qaPlace: place, service: service, cache: cache, initialFresh: weather,
                                     additionalPlaces: cities, initialWaiting: waiting)
        for (index, city) in cities.enumerated() {
            let localHours = hours.map { hour in
                HourForecast(id: hour.id, date: hour.date, temperature: hour.temperature - (index == 0 ? 12 : 4),
                             kind: index == 0 ? .snow : .cloudy, isDay: hour.isDay,
                             precipitationProbability: index == 0 ? 80 : 20)
            }
            model.selectionID = city.id
            model.qaReplaceFreshWeather(sampleWeather(days: days, replacingHours: localHours))
        }
        if freePreview { model.selectionID = place.id }
        if ProcessInfo.processInfo.arguments.contains("-SoradamaQARainAlerts") {
            model.qaEnableRainAlerts()
        }
        if moving {
            var failOnce = ProcessInfo.processInfo.arguments.contains("-SoradamaQALocationFailure")
            model.qaResolveLocation = {
                if failOnce {
                    failOnce = false
                    try await Task.sleep(for: .seconds(1))
                    throw LocationError.unavailable
                }
                return SavedPlace(name: "QA Harbor", detail: "", latitude: place.latitude + 0.01,
                           longitude: place.longitude, isCurrentLocation: true)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-SoradamaQAFahrenheit") { model.setUnits(.fahrenheit) }
        _model = State(initialValue: model)
        _orbStore = State(initialValue: store)
    }

    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-SoradamaQACommuteWidget"),
           let place = model.pages.first, let weather = model.bundles[place.id] {
            let compact = ProcessInfo.processInfo.arguments.contains("-SoradamaQACompactWidth")
            CommuteWidgetView(weather: weather, now: .now, placeName: place.name, units: model.units, live: true)?
                .accessibilityIdentifier("qa.commuteWidget")
                .padding(16)
                .frame(width: compact ? 292 : 338, height: compact ? 141 : 158)
                .background(LinearGradient(colors: weather.kind.skyColors(isDay: weather.isDay),
                                           startPoint: .top, endPoint: .bottom)
                    .overlay(.black.opacity(0.28)))
                .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
        } else {
            presentation
        }
    }

    private var presentation: some View {
        ContentView(qaViewModel: model, orbStore: orbStore)
            .frame(maxWidth: ProcessInfo.processInfo.arguments.contains("-SoradamaQACompactWidth") ? 320 : .infinity)
            .overlay(alignment: .bottomLeading) {
                if let rainPeakUpdates {
                    Button {
                        showsRevisedPeak.toggle()
                        model.qaReplaceFreshWeather(showsRevisedPeak ? rainPeakUpdates.revised : rainPeakUpdates.original)
                    } label: { Text(verbatim: "QA: replace forecast") }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("qa.replaceRainPeak")
                }
            }
    }
}

private final class WeatherPresentationBlockedProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
}

/// Isolated presentation-only harness: no locations, network, cache or settings.
private struct WeatherFailureQAPreview: View {
    @State private var retryCount = 0
    private let saved = ProcessInfo.processInfo.arguments.contains("-SoradamaQASavedWeather")
    private let message = (ProcessInfo.processInfo.arguments.contains("-SoradamaQAOldResponse")
                           ? WeatherServiceError.outdatedCurrentWeather
                           : WeatherServiceError.currentTimeMismatch).soradamaMessage

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(red: 0.07, green: 0.09, blue: 0.22).ignoresSafeArea()
            if saved {
                ScrollView {
                    OfflineBanner(fetchedAt: Date(timeIntervalSince1970: 1_793_500_200),
                                  timeZone: TimeZone(secondsFromGMT: 9 * 3600)!,
                                  message: message, isLoading: false) { retryCount += 1 }
                        .padding()
                }.accessibilityIdentifier("qa.weatherFailure.scroll")
            } else {
                ErrorStateView(message: message, isLoading: false) { retryCount += 1 }
            }
            Text("\(retryCount)")
                .accessibilityIdentifier("qa.weatherFailure.retryCount")
                .padding(8)
        }
    }
}

/// Exercises the real weather page and isolated model using only synthetic responses.
private struct WeatherRecoveryQAPreview: View {
    @State private var model: WeatherViewModel
    @State private var showWallpaper = false
    private let place: SavedPlace

    init() {
        let place = SavedPlace(name: "Synthetic City", detail: "", latitude: 0, longitude: 0)
        self.place = place
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WeatherRecoveryQAProtocol.self]
        let service = WeatherService(session: URLSession(configuration: config))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-recovery-qa-\(UUID().uuidString).json")
        let expiringFresh = ProcessInfo.processInfo.arguments.contains("-SoradamaQAExpiringFreshWeather")
        let age: TimeInterval = expiringFresh || ProcessInfo.processInfo.arguments.contains("-SoradamaQAExpiringWeather")
            ? WeatherSnapshotCache.maximumAge - 15 : 1800
        let sharedExpiryQA = ProcessInfo.processInfo.arguments.contains("-SoradamaQAExpiringSavedAt")
        let savedAt = Date().addingTimeInterval(-WeatherSnapshotCache.maximumAge + 15)
        let futureFreshQA = ProcessInfo.processInfo.arguments.contains("-SoradamaQAFutureFreshWeather")
        let futureCacheQA = ProcessInfo.processInfo.arguments.contains("-SoradamaQAFutureCachedWeather") || futureFreshQA
        let futureOffset = ProcessInfo.processInfo.arguments.contains("-SoradamaQAFutureWeatherSettles")
            ? WeatherService.maximumFutureOffset + 12 : 3600
        let time = futureCacheQA ? Date().addingTimeInterval(futureOffset)
            : (sharedExpiryQA ? savedAt.addingTimeInterval(600) : Date().addingTimeInterval(-age))
        let saved = WeatherBundle(fetchedAt: time, timeZoneID: "UTC", temperature: 12,
                                  apparentTemperature: 11, kind: .cloudy, isDay: true,
                                  humidity: 50, windSpeed: 3, windDirection: 180, pressure: 1013,
                                  uvIndex: nil, visibility: nil, sunrise: time,
                                  sunset: time.addingTimeInterval(43200), hours: [], days: [])
        let initialWeather = ProcessInfo.processInfo.arguments.contains("-SoradamaQANoCachedWeather") || sharedExpiryQA ? nil : saved
        let loader: ((SavedPlace) -> WeatherSnapshotCache.Snapshot?)? = sharedExpiryQA
            ? { selected in WeatherSnapshotCache.Snapshot(place: selected, weather: saved, savedAt: savedAt) }
            : nil
        _model = State(initialValue: WeatherViewModel(qaPlace: place, service: service,
                                                       cache: WeatherCache(fileURL: file),
                                                       cached: futureFreshQA || expiringFresh ? nil : initialWeather,
                                                       snapshotLoader: loader,
                                                       initialFresh: futureFreshQA || expiringFresh ? initialWeather : nil))
    }

    var body: some View {
        ZStack {
            WeatherSkyBackground(weather: model.backgroundBundle)
            WeatherPageView(place: place, viewModel: model, onOpenRadar: {}, orbStore: OrbStore(stores: []))
            if ProcessInfo.processInfo.arguments.contains("-SoradamaQAWallpaperExpiry") {
                VStack {
                    Button("QA Wallpaper") { showWallpaper = true }
                        .accessibilityIdentifier("qa.wallpaper.open")
                    Spacer()
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-SoradamaQAClockNotification") {
                VStack {
                    Button("QA clock change") {
                        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
                    }.accessibilityIdentifier("qa.clock.change")
                    Text("\(model.qaCachedDisplayRevision)")
                        .accessibilityIdentifier("qa.clock.revision")
                    Spacer()
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-SoradamaQARecoveryDiagnostics") {
                VStack {
                    Spacer()
                    Text(verbatim: "calls=\(model.qaEnsureLoadedCalls) requests=\(WeatherRecoveryQAProtocol.requestCount) loading=\(model.loadingIDs.contains(place.id)) cached=\(model.cachedBundleIDs.contains(place.id)) bundle=\(model.bundles[place.id] != nil) error=\(model.errors[place.id] ?? "none")")
                        .font(.system(size: 5))
                        .accessibilityIdentifier("qa.recovery.diagnostics")
                }
            }
        }
        .task {
            let passive = ["-SoradamaQAFutureCachedWeather", "-SoradamaQAFutureFreshWeather", "-SoradamaQAExpiringFreshWeather"]
            if !passive.contains(where: ProcessInfo.processInfo.arguments.contains) {
                await model.ensureLoaded(place.id, force: true)
            }
        }
        .sheet(isPresented: $showWallpaper) {
            WeatherWallpaperSheet(viewModel: model, orbStore: OrbStore(stores: []), close: { showWallpaper = false })
        }
    }
}

private final class WeatherRecoveryQAProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var requests = 0
    static var requestCount: Int { lock.lock(); defer { lock.unlock() }; return requests }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.host == "api.open-meteo.com" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.lock.lock()
        Self.requests += 1
        let requestNumber = Self.requests
        let future = requestNumber == 1 && !ProcessInfo.processInfo.arguments.contains("-SoradamaQAForegroundLocation")
            && !ProcessInfo.processInfo.arguments.contains("-SoradamaQAExpiringFreshWeather")
        Self.lock.unlock()
        let secondOffline = requestNumber == 2 && ProcessInfo.processInfo.arguments.contains("-SoradamaQATwoOfflineAttempts")
        if (future || secondOffline) && ProcessInfo.processInfo.arguments.contains("-SoradamaQAOfflineRecovery") {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let invalidZone = future && ProcessInfo.processInfo.arguments.contains("-SoradamaQAInvalidTimeZone")
        let target = Int(Date().timeIntervalSince1970) + (future && !invalidZone ? 7200 : -900)
        let json = """
        {"latitude":0,"longitude":0,"timezone":"\(invalidZone ? "Invalid/Zone" : "UTC")",
         "current":{"time":\(target),"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":19,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[],"temperature_2m":[],"weather_code":[]},
         "daily":{"time":[],"weather_code":[],"temperature_2m_max":[],"temperature_2m_min":[],"sunrise":[],"sunset":[]}}
        """
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif
