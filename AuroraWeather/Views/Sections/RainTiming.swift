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
        guard weather.kind != .snow, now.timeIntervalSince(weather.fetchedAt) < 3600,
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
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        let dates = weather.hours.map(\.date)
        func time(_ date: Date, after reference: Date) -> String {
            var format = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, timeZone: weather.timeZone).hour()
            if calendar.component(.minute, from: date) != 0 { format = format.minute() }
            var clock = date.formatted(format)
            if let offset = ForecastTimeLabels.repeatedTimeOffset(date, among: dates, in: weather.timeZone) {
                clock += " " + offset
            }
            return calendar.isDate(date, inSameDayAs: reference) ? clock : String(localized: "明日\(clock)", locale: locale)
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
}
