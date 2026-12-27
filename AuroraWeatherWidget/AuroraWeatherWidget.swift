import WidgetKit
import SwiftUI

// MARK: - タイムライン

struct WeatherEntry: TimelineEntry {
    let date: Date
    let placeName: String
    let weather: WeatherBundle?
    let cachedWeatherTime: Date?
    var cachedDeadline: Date? = nil
    var preferences: CommutePreferences = .init()

    var isCached: Bool { cachedWeatherTime != nil }

    static var noPlace: WeatherEntry {
        WeatherEntry(date: .now, placeName: String(localized: "地点を設定"), weather: nil, cachedWeatherTime: nil)
    }

    static let placeholder = WeatherEntry(
        date: .now,
        placeName: String(localized: "東京"),
        weather: nil,
        cachedWeatherTime: nil
    )
}

struct WeatherTimelineProvider: TimelineProvider {
    private let service = WeatherService()

    func placeholder(in context: Context) -> WeatherEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (WeatherEntry) -> Void) {
        Task {
            completion(await makeEntry())
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WeatherEntry>) -> Void) {
        Task {
            let entry = await makeEntry()
            let deadline = entry.cachedDeadline ?? entry.weather?.displayDeadline
            var entries = WeatherSnapshotCache.timelineEntries(current: entry, at: entry.date, expires: deadline) { date in
                WeatherEntry(date: date, placeName: entry.placeName, weather: nil, cachedWeatherTime: nil)
            }
            if context.family == .systemMedium, !entry.isCached, let weather = entry.weather, let deadline {
                // 同じタイムライン内では時刻と背景を固定し、設定変更は次の通常更新で受け取る。
                let transitions = OutingForecast.widgetTransitions(weather: weather, now: entry.date,
                                                                    preferences: entry.preferences)
                    .filter { $0 < deadline }
                    .map { WeatherEntry(date: $0, placeName: entry.placeName, weather: weather,
                                        cachedWeatherTime: nil, preferences: entry.preferences) }
                entries.insert(contentsOf: transitions, at: 1)
            }
            // 30 分ごとに更新
            let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
            completion(Timeline(entries: entries, policy: .after(next)))
        }
    }

    private func makeEntry() async -> WeatherEntry {
        guard let place = SharedStore.lastPlaceIfAvailable() else { return .noPlace }
        do {
            let weather = try await service.fetch(
                latitude: place.latitude,
                longitude: place.longitude
            )
            // 通信中にホームが変わったら、旧地点の結果を共有キャッシュへ保存しない。
            guard let currentPlace = SharedStore.lastPlaceIfAvailable() else { return .noPlace }
            guard currentPlace.id == place.id,
                  currentPlace.latitude == place.latitude,
                  currentPlace.longitude == place.longitude else {
                return cachedEntry(for: currentPlace)
            }
            WeatherSnapshotCache.save(weather, for: currentPlace)
            return WeatherEntry(date: Date(), placeName: currentPlace.name, weather: weather,
                                cachedWeatherTime: nil, preferences: .load())
        } catch {
            guard let currentPlace = SharedStore.lastPlaceIfAvailable() else { return .noPlace }
            return cachedEntry(for: currentPlace)
        }
    }

    private func cachedEntry(for place: SavedPlace) -> WeatherEntry {
        let cached = WeatherSnapshotCache.loadSnapshot(for: place)
        return WeatherEntry(
            date: Date(),
            placeName: place.name,
            weather: cached?.weather,
            // 保存時刻ではなく、表示する天気データに付いた時刻を示す。
            cachedWeatherTime: cached?.weather.fetchedAt,
            cachedDeadline: cached?.displayDeadline
        )
    }
}

// MARK: - ウィジェット定義

struct AuroraWeatherWidget: Widget {
    let kind = "AuroraWeatherWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WeatherTimelineProvider()) { entry in
            AuroraWeatherWidgetView(entry: entry)
        }
        .configurationDisplayName("現在の天気")
        .description("今の天気と気温。中サイズには8時と18時の予報も。時刻と背景は空玉の設定で変えられます。")
        .supportedFamilies([
            .systemSmall, .systemMedium,
            .accessoryCircular, .accessoryRectangular, .accessoryInline,
        ])
    }
}

// MARK: - ビュー

struct AuroraWeatherWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.locale) private var locale
    let entry: WeatherEntry

    private var kind: WeatherKind { entry.weather?.kind ?? .partlyCloudy }
    private var isDay: Bool { entry.weather?.isDay ?? true }

    private var weatherStatusText: String {
        entry.weather?.currentLabel ?? String(localized: "取得できません")
    }

    private var accessibilityText: String {
        guard let weather = entry.weather else {
            return String(localized: "\(entry.placeName)、天気を取得できません")
        }
        let currentConditions = String(
            localized: "\(entry.placeName)、\(weather.currentLabel)、\(degrees(weather.temperature))"
        )
        let partial = family == .systemMedium && hourSample(weather).contains(where: { !$0.hasKnownDaylight })
            ? " · " + String(localized: "時間別の一部を表示できません") : ""
        let date = ForecastTimeLabels.dateTime(weather.fetchedAt, in: weather.timeZone, locale: locale)
        let timestamp = String(localized: "天気の対象日時") + ": " + date
        let source = entry.isCached ? String(localized: "保存済みの天気") + " · " : ""
        return currentConditions + " · " + source + timestamp + partial
    }

    private var isAccessory: Bool {
        switch family {
        case .accessoryCircular, .accessoryRectangular, .accessoryInline:
            return true
        default:
            return false
        }
    }

    private var commuteView: CommuteWidgetView? {
        guard family == .systemMedium, let weather = entry.weather else { return nil }
        return CommuteWidgetView(weather: weather, now: entry.date, placeName: entry.placeName,
                                 units: SharedStore.units(), live: !entry.isCached, preferences: entry.preferences)
    }

    var body: some View {
        let commute = commuteView
        Group {
            if let commute {
                commute
            } else {
                content
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(accessibilityText))
            }
        }
            .containerBackground(for: .widget) {
                if isAccessory {
                    AccessoryWidgetBackground()
                } else if commute != nil, let weather = entry.weather {
                    CommuteBackground(theme: entry.preferences.theme, weather: weather)
                } else if entry.weather == nil {
                    // 取得失敗時に晴れ空の背景を出すと誤解を招くので無彩色にする
                    LinearGradient(
                        colors: [Color(red: 0.25, green: 0.28, blue: 0.38), Color(red: 0.15, green: 0.17, blue: 0.26)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    LinearGradient(
                        colors: kind.skyColors(isDay: isDay),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .overlay(.black.opacity(0.28))
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .systemMedium:
            mediumView
        case .accessoryInline:
            inlineView
        case .accessoryCircular:
            circularView
        case .accessoryRectangular:
            rectangularView
        default:
            smallView
        }
    }

    // MARK: - ロック画面ウィジェット

    @ViewBuilder
    private var inlineView: some View {
        if let weather = entry.weather {
            Label(
                "\(degrees(weather.temperature)) \(weather.currentLabel)",
                systemImage: entry.isCached ? "clock.arrow.circlepath" : weather.currentSymbolName
            )
        } else {
            Text("そらだま --°")
        }
    }

    @ViewBuilder
    private var currentIcon: some View {
        if let weather = entry.weather {
            WeatherIconView(kind: weather.kind, isDay: weather.isDay, rainOrSnow: weather.isRainOrSnow)
        }
    }

    private var circularView: some View {
        VStack(spacing: -1) {
            if entry.weather == nil {
                Image(systemName: "questionmark")
                    .font(.system(size: 13, weight: .semibold))
            } else if entry.isCached {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 13, weight: .semibold))
            } else {
                currentIcon
                    .frame(width: 16, height: 16)
            }
            Text(degrees(entry.weather?.temperature))
                .font(.system(size: 17, weight: .semibold, design: .rounded))
        }
        .widgetAccentable()
    }

    private var rectangularView: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Text(entry.placeName)
                    .minimumScaleFactor(0.35)
                    .lineLimit(1)
                if entry.isCached {
                    Image(systemName: "clock.arrow.circlepath")
                        .accessibilityHidden(true)
                }
            }
            .font(.caption2)
            .opacity(0.8)
            HStack(spacing: 5) {
                if entry.weather != nil {
                    currentIcon
                        .frame(width: 14, height: 14)
                }
                Text(degrees(entry.weather?.temperature))
                    .font(.headline)
                    .widgetAccentable()
            }
            if let weather = entry.weather {
                Text("↑\(degrees(weather.todayMax)) ↓\(degrees(weather.todayMin)) \(weather.currentLabel)")
                    .font(.caption2)
                    .minimumScaleFactor(0.8)
                    .opacity(0.85)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var placeHeading: some View {
        Text(verbatim: entry.placeName)
            .font(.subheadline.weight(.semibold))
            .lineLimit(2)
            .minimumScaleFactor(0.8)
    }

    @ViewBuilder
    private var forecastStamp: some View {
        if let weather = entry.weather {
            let style = Date.FormatStyle(locale: locale, timeZone: weather.timeZone)
                .month(.defaultDigits).day().hour().minute()
            let date = Text(verbatim: weather.fetchedAt.formatted(style))
            let label = entry.isCached ? Text("保存済み予報") : Text("予報")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    label
                    date
                }
                VStack(alignment: .leading, spacing: 0) {
                    label
                    date
                }
            }
            .font(.caption2.weight(.medium))
            .monospacedDigit()
        }
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 2) {
            placeHeading
            forecastStamp
            Spacer(minLength: 0)
            if let weather = entry.weather {
                ViewThatFits(in: .vertical) {
                    VStack(alignment: .leading, spacing: 1) {
                        conditionRow
                        Text(weatherStatusText).font(.caption.weight(.medium))
                        if !entry.isCached, weather.todayMax != nil || weather.todayMin != nil {
                            Text("最高\(degrees(weather.todayMax)) 最低\(degrees(weather.todayMin))")
                                .font(.caption2)
                        }
                    }
                    conditionRow
                }
            } else {
                Text(weatherStatusText).font(.caption)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var conditionRow: some View {
        HStack(spacing: 5) {
            Text(degrees(entry.weather?.temperature))
                .font(.system(size: 30, weight: .light))
            currentIcon
                .frame(width: 22, height: 22)
        }
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 3) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    placeHeading
                    forecastStamp
                }
                VStack(alignment: .leading, spacing: 1) {
                    placeHeading
                    forecastStamp
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    if entry.weather != nil { conditionRow }
                    Text(weatherStatusText)
                        .font(.caption.weight(.medium))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)

                if let weather = entry.weather {
                    VStack(alignment: .leading, spacing: 4) {
                        if hourSample(weather).contains(where: { !$0.hasKnownDaylight }) {
                            Text("時間別の一部を表示できません").font(.caption2).fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(alignment: .bottom, spacing: 6) {
                            ForEach(hourSample(weather).filter(\.hasKnownDaylight)) { hour in
                                VStack(spacing: 5) {
                                    let time = ForecastTimeLabels.time(hour.date, in: weather.timeZone)
                                        .replacingOccurrences(of: "\u{202F}", with: " ")
                                        .replacingOccurrences(of: "\u{00A0}", with: " ")
                                    Text(verbatim: time)
                                        .font(.caption2)
                                        .opacity(0.8)
                                        .multilineTextAlignment(.center)
                                        .fixedSize(horizontal: false, vertical: true)
                                    WeatherIconView(kind: hour.kind, isDay: hour.isDay)
                                        .frame(width: 18, height: 18)
                                    Text(degrees(hour.temperature))
                                        .font(.caption.weight(.semibold))
                                }
                            }
                        }
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func hourSample(_ weather: WeatherBundle) -> [HourForecast] {
        weather.widgetHourForecasts(from: entry.date)
    }

    /// アプリ本体で選んだ気温の単位(摂氏/華氏)に合わせて表示する。
    /// App Group 経由で設定を読むため、アプリとウィジェットで表示が食い違わない。
    private func degrees(_ celsius: Double?) -> String {
        SharedStore.units().degrees(celsius)
    }
}
