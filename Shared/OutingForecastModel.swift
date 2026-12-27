#if os(iOS)
import Foundation

extension HourForecast {
    var usableForOuting: Bool {
        hasKnownDaylight &&
            UnitSystem.celsius.roundedTemperature(temperature) != nil &&
            UnitSystem.fahrenheit.roundedTemperature(temperature) != nil
    }
}

/// 各地点の「次の朝・昼・帰り」。欠けた時刻を別の日や隣の時間で埋めない。
struct OutingForecast {
    struct Stop: Identifiable {
        let hour: Int
        let date: Date
        let tomorrow: Bool
        let forecast: HourForecast?
        let probability: Double?
        var id: Date { date }
    }

    static let maximumAge: TimeInterval = 3600
    let stops: [Stop]
    let zone: TimeZone
    private let commuteHours: [Int]

    init?(weather: WeatherBundle, now: Date, live: Bool, preferences: CommutePreferences? = nil) {
        guard live, weather.canDisplay(at: now), now.timeIntervalSince(weather.fetchedAt) < Self.maximumAge,
              preferences?.isValid != false,
              let timeZone = TimeZone(identifier: weather.timeZoneID) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let hours = weather.hours + weather.additionalMorningHours
        let unique = HourForecast.orderedUnique(hours)
        // 当該分は「今」の列に移動できる。以降は翌日の同じ現地時刻に切り替える。
        guard let minute = calendar.dateInterval(of: .minute, for: now)?.start else { return nil }
        guard let day = calendar.dateInterval(of: .day, for: now) else { return nil }
        func exactHour(_ hour: Int, on date: Date, repeated: Calendar.RepeatedTimePolicy = .first) -> Date? {
            guard let target = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date,
                                             matchingPolicy: .strict, repeatedTimePolicy: repeated),
                  calendar.isDate(target, inSameDayAs: date) else { return nil }
            return target
        }
        let pair = preferences.map { [$0.first, $0.second] } ?? [8, 18]
        let targets = preferences == nil ? [8, 12, 18] : pair
        let upcoming = targets.compactMap { hour -> Stop? in
            // 夏時間で欠けた時刻は補わず、通過後は翌日の同じ時刻を探す。
            var today = exactHour(hour, on: day.start)
            // 時計を戻す日の1回目が過ぎても、同じ日の2回目がまだ来る場合がある。
            if preferences != nil, let first = today, first < minute,
               let last = exactHour(hour, on: day.start, repeated: .last), last >= minute {
                today = last
            }
            let tomorrow = today.map { $0 < minute } ?? (calendar.component(.hour, from: minute) > hour)
            guard let date = tomorrow ? exactHour(hour, on: day.end) : today else { return nil }
            let forecast = unique.first { $0.date == date && $0.usableForOuting }
            return Stop(hour: hour, date: date, tomorrow: tomorrow, forecast: forecast,
                        probability: forecast == nil ? nil : PrecipitationProbability.starting(at: date, in: hours))
        }.sorted { $0.date < $1.date }
        guard upcoming.contains(where: { $0.forecast != nil }) else { return nil }
        stops = upcoming
        zone = timeZone
        commuteHours = pair
    }

    /// 中サイズでは指定の2時刻を使う。片方だけ欠けるときにも、両時刻の見出しを残す。
    var commuteStops: [Stop]? {
        let pair = stops.filter { commuteHours.contains($0.hour) }
        guard pair.count == 2, pair.contains(where: { $0.forecast != nil }) else { return nil }
        return pair
    }

    /// 再取得を待たず、現地の日付や「次の朝・帰り」の切替と鮮度切れを反映する。
    static func widgetTransitions(weather: WeatherBundle, now: Date,
                                  preferences: CommutePreferences = .init()) -> [Date] {
        guard let zone = TimeZone(identifier: weather.timeZoneID), weather.canDisplay(at: now) else { return [] }
        let expiry = weather.fetchedAt.addingTimeInterval(maximumAge)
        guard now < expiry else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // 日付をまたぐ場合は、翌日の0時と0時1分の両方で表示が変わり得る。
        var changes: Set<Date> = [expiry]
        if let midnight = calendar.dateInterval(of: .day, for: now)?.end, midnight < expiry {
            changes.insert(midnight)
        }
        if preferences.isValid {
            for hour in [preferences.first, preferences.second] {
                let target = DateComponents(hour: hour, minute: 1, second: 0)
                if let date = calendar.nextDate(after: now, matching: target, matchingPolicy: .strict),
                   date < expiry { changes.insert(date) }
            }
        }
        return changes.sorted()
    }
}
#endif
