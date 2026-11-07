import SwiftUI

/// 10 日間予報。週全体の最高/最低に対する各日のレンジをグラデーションバーで表す。
struct DailyForecastCard: View {
    let weather: WeatherBundle
    let degrees: (Double) -> String
    private var displayedDays: [DayForecast] { weather.upcomingDays() }

    /// キャッシュ表示中は先頭が昨日以前になりうるので、実日付で「今日」を判定する
    private func isToday(_ day: DayForecast) -> Bool {
        var calendar = Calendar.current
        calendar.timeZone = weather.timeZone
        return calendar.isDate(day.date, inSameDayAs: Date())
    }

    private var weekMin: Double { displayedDays.map(\.tempMin).min() ?? 0 }
    private var weekMax: Double { displayedDays.map(\.tempMax).max() ?? 1 }

    var body: some View {
        GlassCard(title: "10日間予報", systemImage: "calendar") {
            if displayedDays.isEmpty {
                Text("表示できる日別予報がありません")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(displayedDays.enumerated()), id: \.element.id) { index, day in
                        DailyRow(
                            day: day,
                            isToday: isToday(day),
                            weekMin: weekMin,
                            weekMax: weekMax,
                            currentTemperature: isToday(day) ? weather.temperature : nil,
                            timeZone: weather.timeZone,
                            degrees: degrees
                        )
                        if index < displayedDays.count - 1 {
                            Divider()
                                .overlay(Color.white.opacity(0.12))
                        }
                    }
                }
            }
            if displayedDays.contains(where: { HourlyForecastCard.validPrecipitationProbability($0.precipitationProbability) == nil }) {
                Text("— 降水確率の情報なし")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct DailyRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let day: DayForecast
    let isToday: Bool
    let weekMin: Double
    let weekMax: Double
    let currentTemperature: Double?
    let timeZone: TimeZone
    let degrees: (Double) -> String

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibleRow
            } else {
                standardRow
            }
        }
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier("weather.daily.row.\(day.id)")
    }

    private var accessibleRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isToday ? String(localized: "今日") : day.date.weekdayLabel(in: timeZone))
                .font(.callout.weight(isToday ? .bold : .medium))
                .foregroundStyle(.white)
            Text(verbatim: day.date.monthDayLabel(in: timeZone))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
            HStack(spacing: 10) {
                WeatherIconView(kind: day.kind, isDay: true)
                    .frame(width: 22, height: 22)
                Text(verbatim: HourlyForecastCard.precipitationText(day.precipitationProbability))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 1.0))
                    .fixedSize(horizontal: true, vertical: false)
            }
            HStack(spacing: 12) {
                Text(degrees(day.tempMin))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: true, vertical: false)
                TemperatureRangeBar(weekMin: weekMin, weekMax: weekMax, dayMin: day.tempMin, dayMax: day.tempMax, marker: currentTemperature)
                    .frame(minWidth: 20)
                    .frame(height: 5)
                Text(degrees(day.tempMax))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.callout.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var standardRow: some View {
        HStack(spacing: 12) {
            // 三項演算子は String に型推論されるので、Text 任せでは翻訳されない
            VStack(alignment: .leading, spacing: 1) {
                Text(isToday ? String(localized: "今日") : day.date.weekdayLabel(in: timeZone))
                    .font(.callout.weight(isToday ? .bold : .medium))
                    .foregroundStyle(.white)
                Text(verbatim: day.date.monthDayLabel(in: timeZone))
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(minWidth: 44, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)

            VStack(spacing: 1) {
                WeatherIconView(kind: day.kind, isDay: true)
                    .frame(width: 22, height: 22)
                Text(verbatim: HourlyForecastCard.precipitationText(day.precipitationProbability))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 1.0))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: 40)

            Text(degrees(day.tempMin))
                .font(.callout.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 38, alignment: .trailing)

            TemperatureRangeBar(
                weekMin: weekMin,
                weekMax: weekMax,
                dayMin: day.tempMin,
                dayMax: day.tempMax,
                marker: currentTemperature
            )
            .frame(height: 5)

            Text(degrees(day.tempMax))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 38, alignment: .trailing)
        }
    }

    private var accessibilityText: String {
        // 連結で組み立てると翻訳対象として抽出されないため、補間を含む1つのキーにまとめる
        let dayLabel = isToday
            ? String(localized: "今日")
            : String(localized: "\(day.date.weekdayLabel(in: timeZone))曜日")
        let base = String(localized: "\(dayLabel)、\(day.kind.label)、最低\(degrees(day.tempMin))、最高\(degrees(day.tempMax))")
        let datedBase = String(localized: "\(day.date.monthDayLabel(in: timeZone))、\(base)")
        return HourlyForecastCard.precipitationAccessibilityText(base: datedBase, probability: day.precipitationProbability)
    }
}

/// 週レンジの中での、その日の最低〜最高気温を示すバー
private struct TemperatureRangeBar: View {
    let weekMin: Double
    let weekMax: Double
    let dayMin: Double
    let dayMax: Double
    let marker: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let span = max(weekMax - weekMin, 0.1)
            let start = ((dayMin - weekMin) / span).clamped(to: 0...1) * width
            let end = ((dayMax - weekMin) / span).clamped(to: 0...1) * width
            let rangeWidth = min(max(end - start, 6), width)
            let rangeStart = min(start, max(width - rangeWidth, 0))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.black.opacity(0.25))

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: gradientColors,
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: rangeWidth)
                    .offset(x: rangeStart)

                if let marker {
                    let position = ((marker - weekMin) / span).clamped(to: 0...1) * width
                    let markerWidth = min(width, 7)
                    let markerStart = (position - markerWidth / 2).clamped(to: 0...max(width - markerWidth, 0))
                    Circle()
                        .fill(.white)
                        .frame(width: markerWidth, height: markerWidth)
                        .overlay(Circle().stroke(Color.black.opacity(0.3), lineWidth: 1))
                        .offset(x: markerStart)
                }
            }
        }
    }

    private var gradientColors: [Color] {
        let average = (dayMin + dayMax) / 2
        switch average {
        case ..<0:   return [Color(red: 0.45, green: 0.70, blue: 1.0), Color(red: 0.60, green: 0.90, blue: 1.0)]
        case 0..<12: return [Color(red: 0.40, green: 0.80, blue: 0.95), Color(red: 0.55, green: 0.90, blue: 0.65)]
        case 12..<22: return [Color(red: 0.55, green: 0.90, blue: 0.65), Color(red: 1.0, green: 0.85, blue: 0.40)]
        case 22..<30: return [Color(red: 1.0, green: 0.85, blue: 0.40), Color(red: 1.0, green: 0.55, blue: 0.30)]
        default:     return [Color(red: 1.0, green: 0.55, blue: 0.30), Color(red: 0.95, green: 0.30, blue: 0.25)]
        }
    }
}
