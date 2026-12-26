import WidgetKit
import SwiftUI

// MARK: - タイムライン

struct WatchWeatherEntry: TimelineEntry {
    let date: Date
    let placeName: String
    let weather: WeatherBundle?
    let cachedAt: Date?
    let needsPlace: Bool
    var cachedDeadline: Date? = nil

    var isCached: Bool { cachedAt != nil }

    static var noPlace: WatchWeatherEntry {
        WatchWeatherEntry(date: .now, placeName: String(localized: "地点を設定"), weather: nil, cachedAt: nil, needsPlace: true)
    }

    static let placeholder = WatchWeatherEntry(
        date: .now,
        placeName: String(localized: "東京"),
        weather: nil,
        cachedAt: nil,
        needsPlace: false
    )
}

struct WatchWeatherProvider: TimelineProvider {
    private let service = WeatherService()

    func placeholder(in context: Context) -> WatchWeatherEntry { .placeholder }

    func getSnapshot(in context: Context, completion: @escaping (WatchWeatherEntry) -> Void) {
        Task { completion(await makeEntry()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchWeatherEntry>) -> Void) {
        Task {
            let entry = await makeEntry()
            let deadline = entry.cachedDeadline ?? entry.weather?.displayDeadline
            let entries = WeatherSnapshotCache.timelineEntries(current: entry, at: entry.date, expires: deadline) { date in
                WatchWeatherEntry(date: date, placeName: entry.placeName, weather: nil, cachedAt: nil, needsPlace: false)
            }
            // 文字盤は頻繁に見られるので30分ごとに更新する
            let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date())
                ?? Date().addingTimeInterval(1800)
            completion(Timeline(entries: entries, policy: .after(next)))
        }
    }

    private func makeEntry() async -> WatchWeatherEntry {
        guard let place = SharedStore.lastPlaceIfAvailable() else { return .noPlace }
        do {
            let weather = try await service.fetch(
                latitude: place.latitude,
                longitude: place.longitude
            )
            // 取得中に地点が変わったら、旧地点の結果を共有キャッシュへ保存しない。
            guard let currentPlace = SharedStore.lastPlaceIfAvailable() else { return .noPlace }
            guard currentPlace.id == place.id,
                  currentPlace.latitude == place.latitude,
                  currentPlace.longitude == place.longitude else {
                return cachedEntry(for: currentPlace)
            }
            WeatherSnapshotCache.save(weather, for: currentPlace)
            return WatchWeatherEntry(date: Date(), placeName: currentPlace.name, weather: weather, cachedAt: nil, needsPlace: false)
        } catch {
            guard let currentPlace = SharedStore.lastPlaceIfAvailable() else { return .noPlace }
            return cachedEntry(for: currentPlace)
        }
    }

    private func cachedEntry(for place: SavedPlace) -> WatchWeatherEntry {
        let cached = WeatherSnapshotCache.loadSnapshot(for: place)
        return WatchWeatherEntry(
            date: Date(),
            placeName: place.name,
            weather: cached?.weather,
            cachedAt: cached?.weather.fetchedAt,
            needsPlace: false,
            cachedDeadline: cached?.displayDeadline
        )
    }
}

// MARK: - 気温の表示(iPhone 側の単位設定に追従する)

private func degrees(_ celsius: Double?) -> String {
    SharedStore.units().degrees(celsius)
}

private func circularAccessibilityText(_ entry: WatchWeatherEntry) -> String {
    guard let weather = entry.weather else {
        return entry.needsPlace ? String(localized: "地点を設定") : String(localized: "天気を取得できません")
    }
    let currentConditions = String(localized: "\(weather.currentLabel)、\(degrees(weather.temperature))")
    guard entry.isCached else { return currentConditions }
    return String(localized: "保存済みの天気") + " · " + currentConditions + " · " + cachedTimeText(entry)
}

private func rectangularAccessibilityText(_ entry: WatchWeatherEntry) -> String {
    guard let weather = entry.weather else {
        return entry.needsPlace ? String(localized: "地点を設定") : String(localized: "\(entry.placeName)、天気を取得できません")
    }
    let currentConditions = String(
        localized: "\(entry.placeName)、\(weather.currentLabel)、\(degrees(weather.temperature))"
    )
    guard entry.isCached else { return currentConditions }
    return String(localized: "保存済みの天気") + " · " + currentConditions + " · " + cachedTimeText(entry)
}

private func cachedTimeText(_ entry: WatchWeatherEntry) -> String {
    guard let cachedAt = entry.cachedAt else { return "" }
    // 文字盤の更新が遅れても経過時間が固定されないよう、データ自体の時刻を示す。
    return String(localized: "天気の対象日時")
        + ": "
        + ForecastTimeLabels.dateTime(cachedAt, in: entry.weather?.timeZone ?? .current, locale: .current)
}

// MARK: - 円形(文字盤の丸い枠)

struct SoradamaCircularComplication: Widget {
    let kind = "SoradamaCircularComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchWeatherProvider()) { entry in
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: -1) {
                    if entry.isCached {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                    } else if let weather = entry.weather {
                        WeatherIconView(kind: weather.kind, isDay: weather.isDay, rainOrSnow: weather.isRainOrSnow)
                            .frame(width: 14, height: 14)
                    } else {
                        // 取得失敗時に晴れアイコンを捏造しない
                        Image(systemName: "questionmark")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(degrees(entry.weather?.temperature))
                        .font(.system(size: 17, weight: .medium, design: .rounded))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                }
            }
            .containerBackground(.clear, for: .widget)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(circularAccessibilityText(entry)))
        }
        .configurationDisplayName("天気")
        .description("現在の天気と気温を表示します。")
        .supportedFamilies([.accessoryCircular])
    }
}

// MARK: - 長方形(文字盤の横長の枠)

struct SoradamaRectangularComplication: Widget {
    let kind = "SoradamaRectangularComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchWeatherProvider()) { entry in
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let weather = entry.weather {
                        WeatherIconView(kind: weather.kind, isDay: weather.isDay, rainOrSnow: weather.isRainOrSnow)
                            .frame(width: 13, height: 13)
                    }
                    Text(entry.placeName)
                        .font(.caption2)
                        .minimumScaleFactor(0.35)
                        .lineLimit(1)
                    if entry.isCached {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption2)
                            .accessibilityHidden(true)
                    }
                }
                Text(degrees(entry.weather?.temperature))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                if let weather = entry.weather {
                    Text("最高\(degrees(weather.todayMax)) 最低\(degrees(weather.todayMin))")
                        .font(.system(size: 11))
                        .opacity(0.75)
                        .lineLimit(1)
                } else {
                    Text("取得できません")
                        .font(.system(size: 11))
                        .opacity(0.75)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.clear, for: .widget)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(rectangularAccessibilityText(entry)))
        }
        .configurationDisplayName("天気(詳細)")
        .description("地点名・気温・最高最低を表示します。")
        .supportedFamilies([.accessoryRectangular])
    }
}

// MARK: - インライン(文字盤の1行テキスト)

struct SoradamaInlineComplication: Widget {
    let kind = "SoradamaInlineComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchWeatherProvider()) { entry in
            Text(inlineText(entry))
                .containerBackground(.clear, for: .widget)
                .accessibilityLabel(Text(rectangularAccessibilityText(entry)))
        }
        .configurationDisplayName("天気(1行)")
        .description("気温と天気を1行で表示します。")
        .supportedFamilies([.accessoryInline])
    }

    private func inlineText(_ entry: WatchWeatherEntry) -> String {
        guard let weather = entry.weather else {
            return entry.needsPlace ? String(localized: "地点を設定") : String(localized: "そらだま --°")
        }
        let prefix = entry.isCached ? "↻ " : ""
        return "\(prefix)\(degrees(weather.temperature)) \(weather.currentLabel)"
    }
}

// MARK: - バンドル

@main
struct SoradamaWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        SoradamaCircularComplication()
        SoradamaRectangularComplication()
        SoradamaInlineComplication()
    }
}
