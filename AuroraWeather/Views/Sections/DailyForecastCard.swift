import SwiftUI

/// 10 日間予報。週全体の最高/最低に対する各日のレンジをグラデーションバーで表す。
struct DailyForecastCard: View {
    let weather: WeatherBundle
    let degrees: (Double) -> String
    var now: Date = .now
    var isCached = false
    var showsLastKnownLocation = false

    struct RowTarget: Hashable { let date: Date }
    var restoreRow: (RowTarget) -> Void = { _ in }

    private var detailNotice: String? {
        var notes: [String] = []
        if showsLastKnownLocation { notes.append(String(localized: "前に確認した地点の予報です。")) }
        if isCached {
            let timestamp = ForecastTimeLabels.dateTime(weather.fetchedAt, in: weather.timeZone, locale: .current)
            notes.append(String(localized: "保存済みの予報（\(timestamp)）"))
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    /// The ten-day window follows local calendar days, including DST changes.
    static func forecastDays(weather: WeatherBundle, now: Date) -> [DayForecast] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        let today = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 10, to: today) else { return [] }
        return weather.upcomingDays(from: now).filter { $0.date < end }
    }

    static func precipitationAccessibilityText(base: String, probability: Double?) -> String {
        guard let probability = PrecipitationProbability.displayedInteger(probability) else {
            return String(localized: "\(base)、一日の最大降水確率は情報なし")
        }
        return String(localized: "\(base)、一日の最大降水確率\(probability)パーセント")
    }

    /// キャッシュ表示中は先頭が昨日以前になりうるので、実日付で「今日」を判定する
    private func isToday(_ day: DayForecast) -> Bool {
        var calendar = Calendar.current
        calendar.timeZone = weather.timeZone
        return calendar.isDate(day.date, inSameDayAs: now)
    }

    static func currentTemperature(for day: DayForecast, weather: WeatherBundle, now: Date) -> Double? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        guard calendar.isDate(day.date, inSameDayAs: now),
              calendar.isDate(weather.fetchedAt, inSameDayAs: now) else { return nil }
        return weather.temperature
    }

    var body: some View {
        let displayedDays = Self.forecastDays(weather: weather, now: now)
        let hasDetail = displayedDays.contains { $0.precipitationHours?.isEmpty == false }
        let notice = detailNotice
        let weekMin = displayedDays.map(\.tempMin).min() ?? 0
        let weekMax = displayedDays.map(\.tempMax).max() ?? 1
        GlassCard(title: "10日間予報", systemImage: "calendar") {
            if displayedDays.isEmpty {
                Text("表示できる日別予報がありません")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                DisclosureGroup {
                    if hasDetail {
                        Text("日付をタップすると、時間帯ごとの確率と量が分かります。今日は今の時間帯からの予想です。時間の表示がない日は一日分です。雪は水に換算しています。")
                            .font(.footnote)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("「最大」は、その日でいちばん雨や雪が降りやすい時間帯の確率です。日本周辺では、天気マークと降水確率に異なる予報モデルを使うことがあり、晴れのマークでも高い値が出ることがあります。")
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("weather.daily.precipitationExplanation")
                } label: {
                    Text(hasDetail ? "降水量と確率の見方" : "降水確率の見方")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .accessibilityIdentifier("weather.daily.precipitationHelp")
                }
                .tint(Color(red: 0.66, green: 0.90, blue: 1))
                .foregroundStyle(.white.opacity(0.9))

                VStack(spacing: 0) {
                    ForEach(Array(displayedDays.enumerated()), id: \.element.date) { index, day in
                        DailyRow(
                            day: day,
                            isToday: isToday(day),
                            rain: DailyPrecipitation(day: day, now: now, timeZone: weather.timeZone),
                            detailNotice: notice,
                            onDismiss: { restoreRow(RowTarget(date: day.date)) },
                            weekMin: weekMin,
                            weekMax: weekMax,
                            currentTemperature: Self.currentTemperature(for: day, weather: weather, now: now),
                            timeZone: weather.timeZone,
                            degrees: degrees
                        )
                        .id(RowTarget(date: day.date))
                        if index < displayedDays.count - 1 {
                            Divider()
                                .overlay(Color.white.opacity(0.12))
                        }
                    }
                }
            }
            if !displayedDays.isEmpty && displayedDays.count < 10 {
                Text("一部の日の予報を表示できません")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("weather.daily.partialNotice")
            }
        }
    }
}

private struct DailyRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @State private var showingDetail = false
    let day: DayForecast
    let isToday: Bool
    let rain: DailyPrecipitation?
    let detailNotice: String?
    let onDismiss: () -> Void
    let weekMin: Double
    let weekMax: Double
    let currentTemperature: Double?
    let timeZone: TimeZone
    let degrees: (Double) -> String

    var body: some View {
        if let rain {
            Button { showingDetail = true } label: { row }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityText)
                .accessibilityHint(Text("時間帯別の降水確率と降水量を表示します"))
                .accessibilityIdentifier("weather.daily.row.\(day.id)")
                .sheet(isPresented: $showingDetail, onDismiss: onDismiss) {
                    DailyRainDetail(day: day, rain: rain, timeZone: timeZone, notice: detailNotice)
                }
        } else {
            // Older caches have only the daily maximum.
            row
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityText)
                .accessibilityIdentifier("weather.daily.row.\(day.id)")
        }
    }

    private var row: some View {
        Group {
            if dynamicTypeSize >= .xxLarge {
                stackedRow
            } else {
                standardRow
            }
        }
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var standardRow: some View {
        HStack(alignment: .top, spacing: 10) {
            dayHeading
                .frame(minWidth: 44, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    condition
                    Spacer(minLength: 0)
                    temperatureRange
                        .frame(minWidth: 108, idealWidth: 130, maxWidth: 150)
                }
                precipitationText
            }
        }
    }

    private var stackedRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            dayHeading
            condition
            precipitationText
            temperatureRange
        }
    }

    private var dayHeading: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(isToday ? String(localized: "今日") : day.date.weekdayLabel(in: timeZone))
                .font(.callout.weight(isToday ? .bold : .medium))
            Text(verbatim: day.date.monthDayLabel(in: timeZone))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
        }
        .foregroundStyle(.white)
    }

    private var condition: some View {
        HStack(spacing: 5) {
            WeatherIconView(kind: day.kind, isDay: true)
                .frame(width: 22, height: 22)
            Text(verbatim: day.kind.label)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.white)
    }

    private var precipitationText: some View {
        Group {
            if let rain {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
                layout {
                    Text(verbatim: [rain.coverage, rain.summary].compactMap { $0 }.joined(separator: " · "))
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        Text(verbatim: RainStrength.amountText(rain.summaryAmount, locale: locale))
                            .fontWeight(.semibold)
                            .layoutPriority(1)
                        if dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                }
            } else if let percent = PrecipitationProbability.displayedInteger(day.precipitationProbability) {
                Text("雨や雪の確率　最大\(percent)%")
            } else {
                Text("雨や雪の確率　情報なし")
            }
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(Color(red: 0.75, green: 0.93, blue: 1.0))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var temperatureRange: some View {
        HStack(spacing: 5) {
            Text(degrees(day.tempMin))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize()
                .frame(minWidth: 28, alignment: .trailing)
            TemperatureRangeBar(weekMin: weekMin, weekMax: weekMax, dayMin: day.tempMin, dayMax: day.tempMax, marker: currentTemperature)
                .frame(height: 5)
            Text(degrees(day.tempMax))
                .foregroundStyle(.white)
                .fixedSize()
                .frame(minWidth: 28, alignment: .trailing)
        }
        .font(.callout.weight(.medium).monospacedDigit())
    }

    private var accessibilityText: String {
        // 連結で組み立てると翻訳対象として抽出されないため、補間を含む1つのキーにまとめる
        let dayLabel = isToday
            ? String(localized: "今日")
            : String(localized: "\(day.date.weekdayLabel(in: timeZone))曜日")
        let base = String(localized: "\(dayLabel)、\(day.kind.label)、最低\(degrees(day.tempMin))、最高\(degrees(day.tempMax))")
        let datedBase = String(localized: "\(day.date.monthDayLabel(in: timeZone))、\(base)")
        if let rain {
            let amount = rain.summaryAmount.map { RainStrength.amountText($0, locale: locale) }
            return [datedBase, rain.coverage, rain.summary, amount].compactMap { $0 }.joined(separator: ", ")
        }
        return DailyForecastCard.precipitationAccessibilityText(base: datedBase, probability: day.precipitationProbability)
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
