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

    init?(weather: WeatherBundle, now: Date, live: Bool) {
        guard live, weather.canDisplay(at: now), now.timeIntervalSince(weather.fetchedAt) < Self.maximumAge,
              let timeZone = TimeZone(identifier: weather.timeZoneID) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let hours = weather.hours + weather.additionalMorningHours
        let unique = HourForecast.orderedUnique(hours)
        // 当該分は「今」の列に移動できる。以降は翌日の同じ現地時刻に切り替える。
        guard let minute = calendar.dateInterval(of: .minute, for: now)?.start else { return nil }
        let start = calendar.startOfDay(for: now)
        let upcoming = [8, 12, 18].compactMap { hour -> Stop? in
            guard let today = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: start,
                                            matchingPolicy: .strict),
                  calendar.isDate(today, inSameDayAs: start) else { return nil }
            let tomorrow = today < minute
            guard let date = calendar.date(byAdding: .day, value: tomorrow ? 1 : 0, to: today),
                  calendar.component(.hour, from: date) == hour else { return nil }
            let forecast = unique.first { $0.date == date && $0.usableForOuting }
            return Stop(hour: hour, date: date, tomorrow: tomorrow, forecast: forecast,
                        probability: forecast == nil ? nil : PrecipitationProbability.starting(at: date, in: hours))
        }.sorted { $0.date < $1.date }
        guard upcoming.contains(where: { $0.forecast != nil }) else { return nil }
        stops = upcoming
        zone = timeZone
    }

    /// 中サイズでは昼を省く。片方だけ欠けるときにも、両時刻の見出しを残す。
    var commuteStops: [Stop]? {
        let pair = stops.filter { $0.hour == 8 || $0.hour == 18 }
        guard pair.count == 2, pair.contains(where: { $0.forecast != nil }) else { return nil }
        return pair
    }

    /// 再取得を待たず、現地の日付や「次の朝・帰り」の切替と鮮度切れを反映する。
    static func widgetTransitions(weather: WeatherBundle, now: Date) -> [Date] {
        guard let zone = TimeZone(identifier: weather.timeZoneID), weather.canDisplay(at: now) else { return [] }
        let expiry = weather.fetchedAt.addingTimeInterval(maximumAge)
        guard now < expiry else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // 8:00 / 18:00 の1分間は本体と同様に当日の予報を表示する。
        let changes = [calendar.dateInterval(of: .day, for: now)?.end,
                       calendar.date(bySettingHour: 8, minute: 1, second: 0, of: now, matchingPolicy: .strict),
                       calendar.date(bySettingHour: 18, minute: 1, second: 0, of: now, matchingPolicy: .strict)]
        return changes.compactMap { $0 }.filter { now < $0 && $0 < expiry }.sorted() + [expiry]
    }
}
#endif
