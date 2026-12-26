import SwiftUI

/// 24 時間分の毎時予報を横スクロールで表示するカード
struct HourlyForecastCard: View {
    let weather: WeatherBundle
    let degrees: (Double) -> String
    var now: Date = .now
    var focusRequest: FocusRequest? = nil
    var live = true
    @Environment(\.locale) private var locale
    @AccessibilityFocusState(for: .voiceOver) private var focusedHour: Date?

    enum ScrollTarget { case columns }

    /// The same peak can be opened again after swiping to a different column.
    struct FocusRequest: Equatable {
        let date: Date
        private let id = UUID()

        let isOuting: Bool

        init(date: Date, isOuting: Bool = false) {
            self.date = date
            self.isOuting = isOuting
        }
    }

    private var forecastCalendar: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = weather.timeZone
        return calendar
    }

    static func hoursForDisplay(_ hours: [HourForecast], now: Date, calendar: Calendar) -> [HourForecast] {
        let originalCutoff = now.addingTimeInterval(-30 * 60)
        let currentHour = calendar.dateInterval(of: .hour, for: now)
        return HourForecast.orderedUnique(hours).filter { $0.date >= originalCutoff || currentHour?.contains($0.date) == true }
    }

    /// 24時間分を列にし、その次の時刻は最後の列の降水確率を求めるために残す。
    static func columnsForDisplay(_ hours: [HourForecast], now: Date, calendar: Calendar) -> [HourForecast] {
        guard let hourStart = calendar.dateInterval(of: .hour, for: now)?.start else { return [] }
        let end = hourStart.addingTimeInterval(24 * 3600)
        return hoursForDisplay(hours, now: now, calendar: calendar).filter { $0.date < end }
    }

    /// A peak already in progress can start at "now", partway through the displayed column.
    static func focusableHour(containing date: Date, weather: WeatherBundle, now: Date) -> Date? {
        var calendar = Calendar.current
        calendar.timeZone = weather.timeZone
        let columns = columnsForDisplay(weather.hours, now: now, calendar: calendar)
        return columns.first {
            $0.hasKnownDaylight && $0.date <= date && date < $0.date.addingTimeInterval(3600)
                && PrecipitationProbability.starting(at: $0.date, in: weather.hours) != nil
        }?.date
    }

    /// Compare absolute times so a change in local UTC offset does not hide gaps.
    static func hasMissingHours(_ hours: [HourForecast], now: Date, calendar: Calendar) -> Bool {
        guard let first = hours.first, let last = hours.last,
              let start = calendar.dateInterval(of: .hour, for: now)?.start else { return false }
        if zip(hours, hours.dropFirst()).contains(where: { pair in pair.1.date.timeIntervalSince(pair.0.date) > 3600 }) { return true }
        let end = start.addingTimeInterval(24 * 3600)
        return first.date >= start.addingTimeInterval(3600) || last.date < end.addingTimeInterval(-3600)
    }

    /// 「今」と表示してよいコマ。オフラインでキャッシュを見ているときは
    /// 先頭が過去の時刻になっているので、配列の先頭かどうかで判断してはいけない。
    static func currentHourIndex(in hours: [HourForecast], now: Date, calendar: Calendar) -> Int? {
        hours.firstIndex {
            calendar.isDate($0.date, equalTo: now, toGranularity: .hour)
        }
    }

    func showsForecastTime(for hour: HourForecast) -> Bool {
        live && weather.timeZoneID == "Asia/Tokyo" && (weather.kind == .snow || weather.isRainOrSnow)
            && (hour.kind == .rain || hour.kind == .drizzle)
            && forecastCalendar.isDate(weather.fetchedAt, equalTo: hour.date, toGranularity: .hour)
            && weather.canDisplay(at: now)
    }

    static func accessibilityTimeLabel(
        isCurrentHour: Bool,
        date: Date,
        timeZone: TimeZone,
        offset: String? = nil
    ) -> String {
        let dayLabel = date.monthDayLabel(in: timeZone)
        let hourLabel = ForecastTimeLabels.time(date, in: timeZone)
        let label = isCurrentHour
            ? String(localized: "現在の時間帯、\(dayLabel)、\(hourLabel)")
            : String(localized: "\(dayLabel)、\(hourLabel)")
        guard let offset else { return label }
        return String(localized: "\(label)、\(offset)")
    }

    /// 先頭、現地の日付が変わる列、傘の案内から開いた列に日付を添える。
    static func showsDate(at index: Int, in hours: [HourForecast], timeZone: TimeZone, selectedDate: Date? = nil) -> Bool {
        guard hours.indices.contains(index) else { return false }
        if index == 0 || hours[index].date == selectedDate { return true }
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
        guard let probability = PrecipitationProbability.displayedInteger(probability) else { return "—" }
        return "\(probability)%"
    }

    static var forecastExplanation: String {
        String(localized: "気温・天気は各時刻、降水確率はその時刻から1時間の予報です。「今」は現在の時間帯を示します。")
    }

    static func precipitationAccessibilityText(base: String, probability: Double?) -> String {
        guard let probability = PrecipitationProbability.displayedInteger(probability) else {
            return String(localized: "\(base)、表示時刻から1時間の降水確率は情報なし")
        }
        return String(localized: "\(base)、表示時刻から1時間の降水確率\(probability)パーセント")
    }

    static func accessibilityTemperature(_ formatted: String) -> String {
        formatted == "--°" ? String(localized: "気温の情報なし") : formatted
    }

    func rainMarkers(through last: Date?) -> [Date: RainTiming.Change] {
        guard live, let last, last > now else { return [:] }
        let changes = RainTiming.transitions(weather: weather, window: DateInterval(start: now, end: last))
        return Dictionary(uniqueKeysWithValues: changes.map { ($0.date, $0.change) })
    }

    // 8:01の「明日の朝」は通常の24列の先。選んだ時だけそこまで表示する。
    func visibleColumns(hours: [HourForecast], calendar: Calendar) -> [HourForecast] {
        guard let request = focusRequest, request.isOuting,
              let start = calendar.dateInterval(of: .hour, for: now)?.start else {
            return Self.columnsForDisplay(weather.hours, now: now, calendar: calendar)
        }
        let end = start.addingTimeInterval(24 * 3600)
        return Self.hoursForDisplay(hours, now: now, calendar: calendar).filter {
            $0.date < end || $0.date <= request.date
        }
    }

    var body: some View {
        // 表示時刻と配列を一度だけ確定し、日付の変わり目でも各列の判断を揃える。
        let calendar = forecastCalendar
        let hours = weather.hours + weather.additionalMorningHours
        let candidateHours = visibleColumns(hours: hours, calendar: calendar)
        let displayedHours = candidateHours.filter(\.hasKnownDaylight)
        let currentHourIndex = Self.currentHourIndex(in: displayedHours, now: now, calendar: calendar)
        let markers = rainMarkers(through: displayedHours.last?.date)
        let amounts = HourForecast.amountsByStart(hours)
        let showAmounts = displayedHours.contains { amounts[$0.date] != nil }
        let allDates = hours.map(\.date)
        let offsets = displayedHours.map { ForecastTimeLabels.repeatedTimeOffset($0.date, among: allDates, in: weather.timeZone) }
        let hasRepeatedTime = offsets.contains { $0 != nil }
        GlassCard(title: "時間ごとの予報", systemImage: "clock") {
            // ホームで降り始めなどを優先した時だけ、同じ10時間の確率をここに移す。
            let summary = UmbrellaForecast(weather: weather, now: now, live: live)
            if summary.rainTiming != nil,
               focusRequest.map({ summary.window.contains($0.date) }) ?? true,
               let maximum = PrecipitationProbability.displayedInteger(summary.peak?.probability) {
                Text("今後10時間の最大降水確率 \(maximum)%")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if Self.hasMissingHours(candidateHours, now: now, calendar: calendar) {
                Text("一部の時間帯の予報がありません")
                    .font(.caption)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("weather.hourly.missingHours")
            }
            if candidateHours.contains(where: { !$0.hasKnownDaylight }) {
                Text("昼夜を確認できない時間帯は表示していません")
                    .font(.caption)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("weather.hourly.unknownDaylight")
            }
            if displayedHours.isEmpty {
                Text("表示できる時間別予報がありません")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(displayedHours.enumerated()), id: \.element.date) { index, hour in
                                // 雨雪の判定が現在値と違う場合は「今」ではなく元の予報時刻を示す。
                                // その時刻の気温と天気を一組で残し、読み上げも同じ時刻にそろえる。
                                let isNow = index == currentHourIndex && !showsForecastTime(for: hour)
                                let marker = markers[hour.date]
                                let amount = amounts[hour.date]
                                let offset = offsets[index]
                                let probability = PrecipitationProbability.starting(at: hour.date, in: hours)
                                VStack(spacing: showAmounts ? 4 : 8) {
                                    // 非表示の列も同じ高さを確保し、時刻と気温の位置を揃える。
                                    Text(verbatim: hour.date.monthDayLabel(in: weather.timeZone))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .opacity(Self.showsDate(at: index, in: displayedHours, timeZone: weather.timeZone,
                                                                selectedDate: focusRequest?.date) ? 1 : 0)
                                        .accessibilityHidden(true)

                                    // 三項演算子の型は String に落ちるため、Text 任せでは翻訳されない。
                                    // ここだけ明示的に localized を通す。
                                    Text(isNow ? String(localized: "今") : ForecastTimeLabels.time(hour.date, in: weather.timeZone))
                                        .font(.footnote.weight(isNow ? .bold : .medium))
                                        .foregroundStyle(.white.opacity(isNow ? 1 : 0.75))
                                    if hasRepeatedTime {
                                        Text(verbatim: offset ?? "UTC+0")
                                            .font(.caption2)
                                            .foregroundStyle(.white.opacity(0.85))
                                            .opacity(offset == nil ? 0 : 1)
                                    }

                                    VStack(spacing: 3) {
                                        WeatherIconView(kind: hour.kind, isDay: hour.isDay)
                                            .frame(width: 26, height: 26)

                                        Text(verbatim: Self.precipitationText(probability))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Color(red: 0.68, green: 0.92, blue: 1.0))
                                    }

                                    if showAmounts {
                                        Text(verbatim: RainStrength.amountText(amount, locale: locale))
                                            .font(.caption2.weight((amount ?? 0) >= 10 ? .bold : .medium))
                                            .foregroundStyle((amount ?? 0) > 0
                                                ? Color(red: 0.68, green: 0.92, blue: 1)
                                                : .white.opacity(0.75))
                                            .fixedSize()
                                    }

                                    Text(degrees(hour.temperature))
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(.white)

                                    if !markers.isEmpty {
                                        // 空欄も1行分確保し、すべての列で時刻・気温の高さをそろえる。
                                        Text(verbatim: marker?.label ?? " ")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(marker == .stops
                                                ? Color(red: 0.66, green: 0.96, blue: 0.82)
                                                : Color(red: 0.68, green: 0.92, blue: 1))
                                            .fixedSize()
                                    }
                                }
                                .monospacedDigit()
                                .padding(.horizontal, 5)
                                .padding(.vertical, 6)
                                .background {
                                    if focusRequest?.date == hour.date {
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(Color.indigo.opacity(0.36))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 12).strokeBorder(Color(red: 0.62, green: 0.91, blue: 1), lineWidth: 1.4)
                                            }
                                    } else if isNow {
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(Color.cyan.opacity(0.14))
                                    }
                                }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(accessibilityText(isCurrentHour: isNow, hour: hour, probability: probability, offset: offset, marker: marker, showAmounts: showAmounts, amount: amount))
                                .accessibilityAddTraits(focusRequest?.date == hour.date ? .isSelected : [])
                                .accessibilityFocused($focusedHour, equals: hour.date)
                                .accessibilityIdentifier("weather.hourly.hour.\(hour.id)")
                                .id(hour.date)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .accessibilityIdentifier("weather.hourly.scroll")
                    .onChange(of: focusRequest, initial: true) { _, request in
                        guard let date = request?.date, displayedHours.contains(where: { $0.date == date }) else { return }
                        reader.scrollTo(date, anchor: .center)
                        focusedHour = date
                    }
                }
                .id(ScrollTarget.columns)
            }

            if !displayedHours.isEmpty {
                Text(showAmounts
                     ? String(localized: "気温・天気は各時刻、降水確率と降水量はその時刻から1時間の予報です。「今」は現在の時間帯を示します。")
                     : Self.forecastExplanation)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("weather.hourly.forecastExplanation")
            }

            if showAmounts && displayedHours.contains(where: { amounts[$0.date] == nil }) {
                Text("— 降水量の情報なし")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
            }

            if displayedHours.contains(where: { degrees($0.temperature) == "--°" }) {
                Text("気温の情報なし")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("weather.hourly.missingTemperature")
            }

            if displayedHours.contains(where: { PrecipitationProbability.starting(at: $0.date, in: weather.hours) == nil }) {
                Text("— 降水確率の情報なし")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func accessibilityText(isCurrentHour: Bool, hour: HourForecast, probability: Double?, offset: String?, marker: RainTiming.Change?,
                                   showAmounts: Bool, amount: Double?) -> String {
        // 連結で組み立てると翻訳対象として抽出されないため、補間を含むキーにまとめる
        let timeLabel = Self.accessibilityTimeLabel(
            isCurrentHour: isCurrentHour,
            date: hour.date,
            timeZone: weather.timeZone,
            offset: offset
        )
        let temperature = Self.accessibilityTemperature(degrees(hour.temperature))
        let base: String
        if let marker {
            base = String(localized: "\(timeLabel)、\(hour.kind.label)、\(marker.label)、\(temperature)")
        } else {
            base = String(localized: "\(timeLabel)、\(hour.kind.label)、\(temperature)")
        }
        let chance = Self.precipitationAccessibilityText(base: base, probability: probability)
        guard showAmounts else { return chance }
        guard let amount else { return String(localized: "\(chance)、降水量は情報なし") }
        if amount > 0 && amount < 0.1 { return String(localized: "\(chance)、降水量は0.1ミリ未満") }
        let number = amount.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
        return String(localized: "\(chance)、降水量は\(number)ミリ")
    }
}
