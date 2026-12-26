import SwiftUI
import Observation
import CoreLocation
import WidgetKit

// MARK: - Watch 用ビューモデル

@Observable
@MainActor
final class WatchWeatherModel {
    var weather: WeatherBundle?
    var placeName: String = SharedStore.lastPlaceIfAvailable()?.name ?? String(localized: "地点を設定")
    var failed = false
    var isLoading = false
    var errorMessage: String?
    private(set) var cachedSnapshot: WeatherSnapshotCache.Snapshot?

    private let service = WeatherService()
    private let locationService = LocationService()
    /// 読み込み中に新しいiPhone設定が届いたら世代を進め、旧結果を適用せず再取得する。
    private var loadGeneration = 0
    private var weatherPlace: SavedPlace?

    func load() async {
        loadGeneration &+= 1
        if let place = SharedStore.lastPlaceIfAvailable() {
            clearWeatherIfDifferent(from: place)
        } else {
            weather = nil
            weatherPlace = nil
            cachedSnapshot = nil
            placeName = String(localized: "地点を設定")
        }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        while true {
            let generation = loadGeneration
            await performLoad(generation: generation)
            if generation == loadGeneration { break }
        }
    }

    private func performLoad(generation: Int) async {
        failed = false
        errorMessage = nil

        let storedPlace = SharedStore.lastPlaceIfAvailable()
        if let storedPlace {
            placeName = storedPlace.isCurrentLocation ? String(localized: "前回確認した地点") : storedPlace.name
        } else {
            placeName = String(localized: "地点を設定")
        }
        if WatchSyncService.hasReceivedSettings, storedPlace == nil {
            weather = nil
            weatherPlace = nil
            cachedSnapshot = nil
            placeName = String(localized: "地点を設定")
            errorMessage = String(localized: "iPhoneで地点を確認してください")
            failed = true
            return
        }

        // iPhone 側から WatchConnectivity で同期された地点を優先する。
        // 以前は現在地を無条件に優先していたため、iPhone で大阪を選んでいても
        // Watch だけ現在地を表示してしまい、2つの端末で違う天気が出ていた。
        var place = storedPlace ?? SharedStore.lastPlace()
        var expectedStoredPlace = place
        clearWeatherIfDifferent(from: place)
        if SharedStore.shouldResolveWatchLocation(hasReceivedSettings: WatchSyncService.hasReceivedSettings, place: place) {
            do {
                let location = try await locationService.currentLocation()
                guard generation == loadGeneration,
                      SharedStore.lastPlace() == expectedStoredPlace else { return }
                // iPhoneから設定をまだ一度も受け取っていないWatchは東京へ固定せず現在地を使う。
                // 同期後は、iPhone側も「現在地」のときだけWatch自身の測位で更新する。
                place = SavedPlace(
                    name: String(localized: "現在地"),
                    detail: "",
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude,
                    isCurrentLocation: true
                )
                SharedStore.saveLastPlace(place)
                expectedStoredPlace = place
                placeName = place.name
                WidgetCenter.shared.reloadAllTimelines()
            } catch {
                guard generation == loadGeneration,
                      SharedStore.lastPlace() == expectedStoredPlace else { return }
                if !WatchSyncService.hasReceivedSettings, !place.isCurrentLocation {
                    // 初回同期も過去のWatch現在地も無い状態では、東京を利用者の
                    // 現在地であるかのように表示せず、位置情報エラーを明示する。
                    weather = nil
                    weatherPlace = nil
                    cachedSnapshot = nil
                    errorMessage = error.soradamaMessage
                    failed = true
                    return
                }
            }
        }
        clearWeatherIfDifferent(from: place)

        do {
            let freshWeather = try await service.fetch(
                latitude: place.latitude,
                longitude: place.longitude
            )
            guard generation == loadGeneration,
                  SharedStore.lastPlace() == expectedStoredPlace else { return }
            weather = freshWeather
            weatherPlace = place
            cachedSnapshot = nil
            WeatherSnapshotCache.save(freshWeather, for: place)
        } catch {
            guard generation == loadGeneration,
                  SharedStore.lastPlace() == expectedStoredPlace else { return }
            if let cached = WeatherSnapshotCache.loadSnapshot(for: place) {
                weather = cached.weather
                weatherPlace = place
                cachedSnapshot = cached
            } else {
                weather = nil
                weatherPlace = nil
                cachedSnapshot = nil
                // 有効なキャッシュもない場合は、圏外の理由を利用者に伝える。
                errorMessage = error.soradamaMessage
                failed = true
            }
        }
    }

    private func clearWeatherIfDifferent(from place: SavedPlace) {
        guard let shown = weatherPlace else { return }
        guard shown.isCurrentLocation != place.isCurrentLocation ||
              shown.latitude != place.latitude || shown.longitude != place.longitude else { return }
        weather = nil
        weatherPlace = nil
        cachedSnapshot = nil
    }

    var displayDeadline: Date? { cachedSnapshot?.displayDeadline ?? weather?.displayDeadline }

    func validateWeather(now: Date = .now) {
        guard let weather, let place = weatherPlace else { return }
        let matches = cachedSnapshot.map { WeatherSnapshotCache.isValid($0, for: place, now: now) } ?? true
        guard !matches || !weather.canDisplay(at: now, deadline: displayDeadline) else { return }
        if cachedSnapshot != nil {
            errorMessage = String(localized: "保存済みの天気を表示できません。更新してください。")
        } else if !WeatherService.hasAcceptableCurrentTime(weather.fetchedAt, relativeTo: now) {
            errorMessage = WeatherServiceError.currentTimeMismatch.soradamaMessage
        } else {
            errorMessage = String(localized: "天気の表示期限が切れました")
        }
        self.weather = nil
        weatherPlace = nil
        cachedSnapshot = nil
        failed = true
    }
}

// MARK: - メイン画面

struct WatchWeatherView: View {
    @State private var model = WatchWeatherModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var clockRevision = 0

    private struct DisplayCheck: Equatable {
        let deadline: Date?
        let clockRevision: Int
    }

    /// iPhone 側から WatchConnectivity で同期された単位で気温を表示する。
    private func degrees(_ celsius: Double?) -> String {
        SharedStore.units().degrees(celsius)
    }

    var body: some View {
        Group {
            if let weather = model.weather {
                content(weather)
            } else if model.failed {
                VStack(spacing: 10) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.title2)
                    Text(model.errorMessage ?? String(localized: "取得に失敗しました"))
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                    Button("再試行") {
                        Task { await model.load() }
                    }
                }
            } else {
                ProgressView("取得中…")
            }
        }
        .task { await model.load() }
        .task(id: DisplayCheck(deadline: model.displayDeadline, clockRevision: clockRevision)) {
            guard let deadline = model.displayDeadline else { return }
            while deadline > Date() && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(deadline.timeIntervalSinceNow)) }
                catch { return }
            }
            if !Task.isCancelled { model.validateWeather() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                clockRevision += 1
                model.validateWeather()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in
            clockRevision += 1
            model.validateWeather()
        }
        .onReceive(NotificationCenter.default.publisher(for: WatchSyncService.settingsDidChange)) { _ in
            Task { await model.load() }
        }
    }

    private func content(_ weather: WeatherBundle) -> some View {
        let candidateHours = weather.futureHourForecasts()
        let futureHours = candidateHours.filter(\.hasKnownDaylight)
        return ZStack {
            LinearGradient(
                colors: weather.kind.skyColors(isDay: weather.isDay),
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 10) {
                    header(weather)
                    if candidateHours.contains(where: { !$0.hasKnownDaylight }) {
                        Text("昼夜を確認できない時間帯は表示していません")
                            .font(.caption2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !futureHours.isEmpty {
                        hourlyCard(weather, hours: futureHours)
                    }
                    if !weather.upcomingDays().isEmpty {
                        dailyCard(weather)
                    }

                    Button {
                        Task { await model.load() }
                    } label: {
                        Label("更新", systemImage: "arrow.clockwise")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white.opacity(0.4))

                    VStack(spacing: 8) {
                        Link("天気データ: Open-Meteo", destination: DataAttribution.openMeteo)
                        Link("ライセンス: CC BY 4.0", destination: DataAttribution.creativeCommons)
                        Link("Open-Meteoの利用条件", destination: DataAttribution.openMeteoLicence)
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 8)
                }
                .padding(.horizontal, 4)
            }
        }
        .foregroundStyle(.white)
    }

    private func header(_ weather: WeatherBundle) -> some View {
        VStack(spacing: 1) {
            WatchForecastHeading(placeName: model.placeName, forecastDate: weather.fetchedAt,
                                 timeZone: weather.timeZone, isCached: model.cachedSnapshot != nil)
            Text(degrees(weather.temperature))
                .font(.system(size: 46, weight: .light))
            HStack(spacing: 5) {
                WeatherIconView(kind: weather.kind, isDay: weather.isDay, rainOrSnow: weather.isRainOrSnow)
                    .frame(width: 16, height: 16)
                Text(weather.currentLabel)
            }
            .font(.footnote)
            Text("最高 \(degrees(weather.todayMax))  最低 \(degrees(weather.todayMin))")
                .font(.caption2)
                .opacity(0.85)
                .padding(.top, 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func hourlyCard(_ weather: WeatherBundle, hours: [HourForecast]) -> some View {
        let dates = weather.hours.map(\.date)
        let hasRepeatedTime = hours.contains { ForecastTimeLabels.repeatedTimeOffset($0.date, among: dates, in: weather.timeZone) != nil }
        let hasMinutes = hours.contains { ForecastTimeLabels.time($0.date, in: weather.timeZone) != $0.date.hourLabel(in: weather.timeZone) }
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(hours) { hour in
                let offset = ForecastTimeLabels.repeatedTimeOffset(hour.date, among: dates, in: weather.timeZone)
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: ForecastTimeLabels.time(hour.date, in: weather.timeZone)).lineLimit(1).minimumScaleFactor(0.7)
                        if let offset { Text(verbatim: offset).font(.caption2).lineLimit(1).minimumScaleFactor(0.7) }
                    }
                    .font(.caption2)
                    .opacity(0.8)
                    .frame(width: hasRepeatedTime || hasMinutes ? 60 : 42, alignment: .leading)
                    WeatherIconView(kind: hour.kind, isDay: hour.isDay)
                        .frame(width: 14, height: 14)
                    Spacer()
                    if let probability = PrecipitationProbability.displayedInteger(PrecipitationProbability.starting(at: hour.date, in: weather.hours)) {
                        Text("\(probability)%")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 1.0))
                            .accessibilityLabel(Text("表示時刻から1時間の降水確率\(probability)パーセント"))
                    } else {
                        Text("—")
                            .font(.system(size: 11, weight: .semibold))
                            .accessibilityLabel(Text("表示時刻から1時間の降水確率は情報なし"))
                    }
                    Text(degrees(hour.temperature))
                        .font(.caption.weight(.semibold))
                        .frame(width: 32, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(10)
        .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func dailyCard(_ weather: WeatherBundle) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(weather.upcomingDays().prefix(5))) { day in
                HStack {
                    Text(day.date.weekdayLabel(in: weather.timeZone))
                        .font(.caption2)
                        .opacity(0.8)
                        .frame(width: 26, alignment: .leading)
                    WeatherIconView(kind: day.kind, isDay: true)
                        .frame(width: 14, height: 14)
                    Spacer()
                    Text(degrees(day.tempMin))
                        .font(.caption2)
                        .opacity(0.65)
                    Text(degrees(day.tempMax))
                        .font(.caption.weight(.semibold))
                        .frame(width: 30, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(10)
        .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

#Preview {
    WatchWeatherView()
}
