#if os(iOS)
import SwiftUI

/// 地点の時刻で朝と帰りを比較する中サイズのウィジェット。背景と余白は WidgetKit 側に任せる。
struct CommuteWidgetView: View {
    @Environment(\.locale) private var locale
    private let weather: WeatherBundle
    private let placeName: String
    private let units: UnitSystem
    private let stops: [OutingForecast.Stop]
    private let theme: CommuteTheme

    init?(weather: WeatherBundle, now: Date, placeName: String, units: UnitSystem, live: Bool,
          preferences: CommutePreferences = .init()) {
        guard let pair = OutingForecast(weather: weather, now: now, live: live, preferences: preferences)?.commuteStops else { return nil }
        self.weather = weather
        self.placeName = placeName
        self.units = units
        self.stops = pair
        self.theme = preferences.theme
    }

    var body: some View {
        Group {
            if theme == .standard {
                standard
            } else {
                seasonal
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .monospacedDigit()
        .foregroundStyle(.white)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
    }

    private var standard: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: placeName)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                let style = Date.FormatStyle(locale: locale, timeZone: weather.timeZone)
                    .month(.defaultDigits).day().hour().minute()
                HStack(spacing: 4) {
                    Text("予報")
                    Text(verbatim: weather.fetchedAt.formatted(style))
                }
                .font(.caption2.weight(.medium))
                .layoutPriority(1)
            }
            HStack(spacing: 7) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(verbatim: units.degrees(weather.temperature))
                            .font(.system(size: 31, weight: .light, design: .rounded))
                        WeatherIconView(kind: weather.kind, isDay: weather.isDay, rainOrSnow: weather.isRainOrSnow)
                            .frame(width: 22, height: 22)
                    }
                    Text(verbatim: weather.currentLabel)
                        .font(.caption.weight(.medium))
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(stops) { stop in
                    Rectangle()
                        .fill(.white.opacity(0.25))
                        .frame(width: 1, height: 54)
                    column(stop)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    // 左の季節の景色は装飾。右の各行には日付、天気、気温、降水確率を残す。
    private var seasonal: some View {
        GeometryReader { bounds in
            VStack(alignment: .trailing, spacing: 7) {
                HStack(spacing: 5) {
                    Text(verbatim: placeName)
                        .font(.subheadline.bold())
                    Spacer(minLength: 0)
                    WeatherIconView(kind: weather.kind, isDay: weather.isDay, rainOrSnow: weather.isRainOrSnow)
                        .frame(width: 19, height: 19)
                    Text(verbatim: units.degrees(weather.temperature)).font(.headline)
                }
                Spacer(minLength: 0)
                ForEach(stops) { stop in
                    HStack(spacing: 5) {
                        // 英語では時刻と曜日を1行に収め、読み上げには今日・明日を残す。
                        let english = locale.language.languageCode?.identifier == "en"
                        let short = stop.date.weekdayLabel(in: weather.timeZone) + " " +
                            ForecastTimeLabels.time(stop.date, in: weather.timeZone)
                        Text(verbatim: english ? short : heading(stop))
                            .font(.subheadline.weight(.semibold))
                            .allowsTightening(true)
                        Spacer(minLength: 0)
                        if let forecast = stop.forecast {
                            WeatherIconView(kind: forecast.kind, isDay: forecast.isDay)
                                .frame(width: 19, height: 19)
                            Text(verbatim: units.degrees(forecast.temperature))
                                .font(.title3.weight(.semibold))
                                .frame(minWidth: 32, alignment: .trailing)
                            let chance = PrecipitationProbability.displayedInteger(stop.probability)
                            HStack(spacing: 2) {
                                Image(systemName: "drop.fill").font(.caption2)
                                Text(verbatim: chance.map { "\($0)%" } ?? "—")
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(red: 0.78, green: 0.9, blue: 1))
                            .frame(minWidth: 44, alignment: .trailing)
                        } else {
                            Text("予報なし").font(.caption)
                        }
                    }
                }
                Spacer(minLength: 0)
                let style = Date.FormatStyle(locale: locale, timeZone: weather.timeZone)
                    .month(.defaultDigits).day().hour().minute()
                HStack(spacing: 4) {
                    Text("予報")
                    Text(verbatim: weather.fetchedAt.formatted(style))
                }.font(.caption2)
            }
            .padding(.leading, bounds.size.width * 0.34)
            .dynamicTypeSize(...DynamicTypeSize.large)
        }
    }

    private func heading(_ stop: OutingForecast.Stop) -> String {
        let day = stop.tomorrow ? String(localized: "明日") : String(localized: "今日")
        return "\(day) \(ForecastTimeLabels.time(stop.date, in: weather.timeZone))"
    }

    private func column(_ stop: OutingForecast.Stop) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: heading(stop))
                .font(.caption.weight(.semibold))
            if let forecast = stop.forecast {
                HStack(spacing: 4) {
                    WeatherIconView(kind: forecast.kind, isDay: forecast.isDay)
                        .frame(width: 20, height: 20)
                    Text(verbatim: units.degrees(forecast.temperature))
                        .font(.title3.weight(.semibold))
                }
                HStack(spacing: 4) {
                    Image(systemName: "umbrella.fill")
                    let chance = PrecipitationProbability.displayedInteger(stop.probability)
                    Text(verbatim: chance.map { "\($0)%" } ?? "—")
                }
                .font(.subheadline.weight(.semibold))
            } else {
                Text("予報なし")
                    .font(.caption)
            }
        }
    }

    private var accessibilityText: String {
        let date = ForecastTimeLabels.dateTime(weather.fetchedAt, in: weather.timeZone, locale: locale)
        let timestamp = String(localized: "天気の対象日時") + ": " + date
        var parts = [placeName, weather.currentLabel, units.degrees(weather.temperature), timestamp]
        for stop in stops {
            parts.append(heading(stop))
            guard let forecast = stop.forecast else {
                parts.append(String(localized: "予報なし"))
                continue
            }
            parts.append(forecast.kind.label)
            parts.append(units.degrees(forecast.temperature))
            if let chance = PrecipitationProbability.displayedInteger(stop.probability) {
                let percent = "\(chance)%"
                parts.append(String(localized: "降水確率\(percent)"))
            } else {
                parts.append(String(localized: "降水確率は不明"))
            }
        }
        return parts.joined(separator: locale.language.languageCode?.identifier == "ja" ? "、" : ", ")
    }
}
#endif
