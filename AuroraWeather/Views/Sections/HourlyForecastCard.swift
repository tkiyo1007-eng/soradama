import SwiftUI

/// 24 時間分の毎時予報を横スクロールで表示するカード
struct HourlyForecastCard: View {
    let weather: WeatherBundle
    let degrees: (Double) -> String
    private var forecastCalendar: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = weather.timeZone
        return calendar
    }

    static func hoursForDisplay(_ hours: [HourForecast], now: Date, calendar: Calendar) -> [HourForecast] {
        let originalCutoff = now.addingTimeInterval(-30 * 60)
        let currentHour = calendar.dateInterval(of: .hour, for: now)
        return hours.filter { $0.date >= originalCutoff || currentHour?.contains($0.date) == true }
    }

    /// 「今」と表示してよいコマ。オフラインでキャッシュを見ているときは
    /// 先頭が過去の時刻になっているので、配列の先頭かどうかで判断してはいけない。
    static func currentHourIndex(in hours: [HourForecast], now: Date, calendar: Calendar) -> Int? {
        hours.firstIndex {
            calendar.isDate($0.date, equalTo: now, toGranularity: .hour)
        }
    }

    static func accessibilityTimeLabel(
        isCurrentHour: Bool,
        date: Date,
        timeZone: TimeZone
    ) -> String {
        if isCurrentHour { return String(localized: "現在") }
        let dayLabel = date.monthDayLabel(in: timeZone)
        let hourLabel = date.hourLabel(in: timeZone)
        return String(localized: "\(dayLabel)、\(hourLabel)")
    }

    /// 横へ送っても翌日の時刻と混同しないよう、先頭と現地の日付の変わり目に日付を添える。
    static func startsNewDay(at index: Int, in hours: [HourForecast], timeZone: TimeZone) -> Bool {
        guard hours.indices.contains(index) else { return false }
        guard index > 0 else { return true }
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        return !calendar.isDate(hours[index - 1].date, inSameDayAs: hours[index].date)
    }

    /// 範囲外・非有限の確率は、0%などの正常値にせず欠測として扱う。
    static func validPrecipitationProbability(_ probability: Double?) -> Double? {
        PrecipitationProbability.valid(probability)
    }

    /// 予報値は低い確率も表示し、欠測とは区別する。
    static func precipitationText(_ probability: Double?) -> String {
        guard let probability = validPrecipitationProbability(probability) else { return "—" }
        return "\(Int(probability))%"
    }

    static func precipitationAccessibilityText(base: String, probability: Double?) -> String {
        guard let probability = validPrecipitationProbability(probability) else {
            return String(localized: "\(base)、降水確率は情報なし")
        }
        return String(localized: "\(base)、降水確率\(Int(probability))パーセント")
    }

    var body: some View {
        // 表示時刻と配列を一度だけ確定し、日付の変わり目でも各列の判断を揃える。
        let now = Date()
        let calendar = forecastCalendar
        let displayedHours = Self.hoursForDisplay(weather.hours, now: now, calendar: calendar)
        let currentHourIndex = Self.currentHourIndex(in: displayedHours, now: now, calendar: calendar)
        GlassCard(title: "時間ごとの予報", systemImage: "clock") {
            if displayedHours.isEmpty {
                Text("表示できる時間別予報がありません")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        ForEach(Array(displayedHours.enumerated()), id: \.element.id) { index, hour in
                            let isNow = index == currentHourIndex
                            VStack(spacing: 10) {
                                // 非表示の列も同じ高さを確保し、時刻と気温の位置を揃える。
                                Text(verbatim: hour.date.monthDayLabel(in: weather.timeZone))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.85))
                                    .opacity(Self.startsNewDay(at: index, in: displayedHours, timeZone: weather.timeZone) ? 1 : 0)
                                    .accessibilityHidden(true)

                                // 三項演算子の型は String に落ちるため、Text 任せでは翻訳されない。
                                // ここだけ明示的に localized を通す。
                                Text(isNow ? String(localized: "今") : hour.date.hourLabel(in: weather.timeZone))
                                    .font(.footnote.weight(isNow ? .bold : .medium))
                                    .foregroundStyle(.white.opacity(isNow ? 1 : 0.75))

                                VStack(spacing: 3) {
                                    WeatherIconView(kind: hour.kind, isDay: hour.isDay)
                                        .frame(width: 26, height: 26)

                                    Text(verbatim: Self.precipitationText(hour.precipitationProbability))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 1.0))
                                }

                                Text(degrees(hour.temperature))
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(accessibilityText(isCurrentHour: isNow, hour: hour))
                            .accessibilityIdentifier("weather.hourly.hour.\(hour.id)")
                        }
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityIdentifier("weather.hourly.scroll")
            }

            if displayedHours.contains(where: { Self.validPrecipitationProbability($0.precipitationProbability) == nil }) {
                Text("— 降水確率の情報なし")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func accessibilityText(isCurrentHour: Bool, hour: HourForecast) -> String {
        // 連結で組み立てると翻訳対象として抽出されないため、補間を含むキーにまとめる
        let timeLabel = Self.accessibilityTimeLabel(
            isCurrentHour: isCurrentHour,
            date: hour.date,
            timeZone: weather.timeZone
        )
        let base = String(localized: "\(timeLabel)、\(hour.kind.label)、\(degrees(hour.temperature))")
        return Self.precipitationAccessibilityText(base: base, probability: hour.precipitationProbability)
    }
}
