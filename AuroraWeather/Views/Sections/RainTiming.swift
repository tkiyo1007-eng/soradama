import Foundation

/// 時刻ごとの天気の変わり目。降水確率は別の期間を表すため、開始・終了の判定には使わない。
struct RainTiming {
    let first: Date
    let startsWithRain: Bool
    let second: Date?
    let returnAfterBreak: Date?

    enum Change {
        case starts, stops, returns

        var label: String {
            switch self {
            case .starts: String(localized: "降り始め")
            case .stops: String(localized: "やみそう")
            case .returns: String(localized: "再び雨")
            }
        }
    }

    init?(weather: WeatherBundle, window: DateInterval) {
        let changes = Self.transitions(weather: weather, window: window)
        guard let initial = changes.first else { return nil }
        first = initial.date
        startsWithRain = initial.change == .stops
        second = changes.dropFirst().first?.date
        returnAfterBreak = startsWithRain ? nil : changes.dropFirst(2).first?.date
    }

    /// ホームは直近10時間、時間別予報は表示中の最終列まで、同じ変わり目を使う。
    static func transitions(weather: WeatherBundle, window: DateInterval) -> [(date: Date, change: Change)] {
        let now = window.start
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        guard weather.kind != .snow, !weather.isRainOrSnow, now.timeIntervalSince(weather.fetchedAt) < 3600,
              WeatherService.hasAcceptableCurrentTime(weather.fetchedAt, relativeTo: now),
              let hourStart = calendar.dateInterval(of: .hour, for: now)?.start else { return [] }
        let hours = HourForecast.orderedUnique(weather.hours)
        // 更新をまたいで前の時間帯の天気が残っているときは、現在のコマと食い違う案内をしない。
        if weather.fetchedAt < hourStart {
            guard let current = hours.first(where: { $0.date == hourStart }),
                  current.kind != .snow, current.kind.isDry == weather.kind.isDry else { return [] }
        }

        var dry = weather.kind.isDry
        var changes = [(date: Date, change: Change)]()
        var previous: Date?
        for hour in hours where hour.date > now && hour.date <= window.end {
            // 欠測・重複・非表示のコマや雪をまたいで、雨の終わりを推定しない。
            guard hour.hasKnownDaylight, hour.kind != .snow else { break }
            if let previous {
                guard hour.date.timeIntervalSince(previous) == 3600 else { break }
            } else if hour.date.timeIntervalSince(now) > 3600 { break }
            previous = hour.date
            if dry != hour.kind.isDry {
                dry = hour.kind.isDry
                let change: Change = dry ? .stops : (changes.isEmpty ? .starts : .returns)
                changes.append((hour.date, change))
            }
        }
        return changes
    }

    func text(now: Date, weather: WeatherBundle, locale: Locale) -> (title: String, detail: String?) {
        func time(_ date: Date, after reference: Date) -> String {
            Self.clock(date, after: reference, weather: weather, locale: locale)
        }
        let when = time(first, after: now)
        if startsWithRain {
            let title = String(localized: "\(when)ごろにやむ見込み", locale: locale)
            let detail = second.map { String(localized: "\(time($0, after: first))ごろから再び雨", locale: locale) }
            return (title, detail)
        }
        let title = String(localized: "\(when)ごろから雨", locale: locale)
        guard let second else { return (title, nil) }
        let end = time(second, after: first)
        if let returnAfterBreak {
            let again = time(returnAfterBreak, after: second)
            return (title, String(localized: "\(end)ごろにやみ、\(again)ごろから再び雨", locale: locale))
        }
        return (title, String(localized: "\(end)ごろにやむ見込み", locale: locale))
    }

    static func clock(_ date: Date, after reference: Date, weather: WeatherBundle, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        let dates = weather.hours.map(\.date)
        var format = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, timeZone: weather.timeZone).hour()
        if calendar.component(.minute, from: date) != 0 { format = format.minute() }
        var clock = date.formatted(format)
        if let offset = ForecastTimeLabels.repeatedTimeOffset(date, among: dates, in: weather.timeZone) {
            clock += " " + offset
        }
        return calendar.isDate(date, inSameDayAs: reference) ? clock : String(localized: "明日\(clock)", locale: locale)
    }
}

/// Hourly totals include snow. Only describe intensity for an uninterrupted rain forecast.
struct RainStrength {
    let start: Date
    let millimeters: Double

    static func strongest(weather: WeatherBundle, window: DateInterval) -> Self? {
        let now = window.start
        guard weather.kind != .snow, !weather.isRainOrSnow, now.timeIntervalSince(weather.fetchedAt) < 3600,
              WeatherService.hasAcceptableCurrentTime(weather.fetchedAt, relativeTo: now) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        guard let start = calendar.dateInterval(of: .hour, for: now)?.start else { return nil }
        let hours = HourForecast.orderedUnique(weather.hours).filter { $0.date >= start }
        guard let first = hours.first, first.date == start,
              weather.fetchedAt >= start || first.kind.isDry == weather.kind.isDry else { return nil }
        let amounts = HourForecast.amountsByStart(hours)
        var best: Self?
        for (hour, next) in zip(hours, hours.dropFirst()) {
            guard hour.date < window.end, next.date.timeIntervalSince(hour.date) == 3600,
                  hour.hasKnownDaylight, next.hasKnownDaylight, hour.kind != .snow, next.kind != .snow else { break }
            let kind = hour.date == start ? weather.kind : hour.kind
            guard !kind.isDry, let amount = amounts[hour.date], amount > (best?.millimeters ?? 0) else { continue }
            best = Self(start: hour.date, millimeters: amount)
        }
        return best
    }

    // 気象庁の「雨の強さと降り方」と「降水に関する用語」に合わせる。
    var label: String {
        switch millimeters {
        case 80...: String(localized: "猛烈な雨")
        case 50...: String(localized: "非常に激しい雨")
        case 30...: String(localized: "激しい雨")
        case 20...: String(localized: "強い雨")
        case 10...: String(localized: "やや強い雨")
        case 3...: String(localized: "雨")
        default: String(localized: "弱い雨")
        }
    }

    func summary(now: Date, weather: WeatherBundle, locale: Locale) -> String {
        let time = RainTiming.clock(start, after: now, weather: weather, locale: locale)
        let amount = Self.amountText(millimeters, locale: locale)
        return String(localized: "\(time)台は\(label)（\(amount)）", locale: locale)
    }

    static func amountText(_ amount: Double?, locale: Locale) -> String {
        guard let amount else { return "—" }
        if amount > 0 && amount < 0.1 { return "<" + 0.1.formatted(.number.locale(locale)) + " mm" }
        return amount.formatted(.number.precision(.fractionLength(0...2)).locale(locale)) + " mm"
    }
}
