import Foundation

/// ホームで取得済みの天気だけを参照する。地点の切り替えや再取得は行わない。
struct ComparisonForecast: Identifiable {
    let place: SavedPlace
    let weather: WeatherBundle?
    var isSaved = false
    var isUnconfirmed = false
    var isLoading = false
    var deadline: Date?
    var savedAt: Date?
    var id: String { place.id }

    @MainActor static func registered(_ model: WeatherViewModel) -> [Self] {
        model.pages.compactMap { place in
            if place.isCurrentLocation && model.needsPrimaryLocation { return nil }
            let key = place.id
            return Self(place: place, weather: model.bundles[key],
                        isSaved: model.cachedBundleIDs.contains(key) || model.errors[key] != nil,
                        isUnconfirmed: place.isCurrentLocation && (model.showsLastKnownLocation || model.refreshingLocation),
                        isLoading: model.loadingIDs.contains(key),
                        deadline: model.cachedWeatherDeadlines[key], savedAt: model.cachedWeatherSavedAt[key])
        }
    }

    enum Availability: Equatable {
        case usable, unconfirmed, loading, unavailable, expired, saved(Date), stale(Date)
    }

    func availability(at now: Date) -> Availability {
        guard !isUnconfirmed else { return .unconfirmed }
        guard let weather, TimeZone(identifier: weather.timeZoneID) != nil else {
            return isLoading ? .loading : .unavailable
        }
        guard weather.canDisplay(at: now, deadline: deadline, savedAt: savedAt) else { return .expired }
        if isSaved { return .saved(weather.fetchedAt) }
        guard now.timeIntervalSince(weather.fetchedAt) < OutingForecast.maximumAge else { return .stale(weather.fetchedAt) }
        return .usable
    }

    /// 同じ現地時刻が二度来る日も、前後の操作は実時間で1時間ずつ進める。
    /// 通常の外出予報と同様に、正時の1分間はその時刻を選べる。
    func instants(from now: Date) -> [Date] {
        guard availability(at: now) == .usable, let weather else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = weather.timeZone
        guard let hour = calendar.dateInterval(of: .hour, for: now) else { return [] }
        let first = now.timeIntervalSince(hour.start) < 60 ? hour.start : hour.end
        return (0..<24).map { first.addingTimeInterval(TimeInterval($0) * 3600) }
    }

    struct Reading {
        let date: Date
        let temperature: Double
        let kind: WeatherKind
        let isDay: Bool
        let probability: Int?
        let orb: DailyOrb
    }

    /// 両地点とも同じ絶対時刻を指定し、地域ごとの予報時刻がずれていても近い値で埋めない。
    func reading(at instant: Date?, now: Date) -> Reading? {
        guard let instant, availability(at: now) == .usable, let weather,
              now.timeIntervalSince(instant) < 60 else { return nil }
        let hours = weather.hours + weather.additionalMorningHours
        let matches = hours.filter { $0.date == instant }
        guard matches.count == 1, let entry = matches.first, entry.usableForOuting else { return nil }
        let chance = PrecipitationProbability.starting(at: instant, in: hours)
        let key = instant.formatted(Date.ISO8601FormatStyle(timeZone: weather.timeZone).year().month().day())
        // 比較画面で描画するだけの空玉。コレクションには記録しない。
        let orb = DailyOrb(dateKey: key, kind: entry.kind, tempMax: entry.temperature, tempMin: entry.temperature,
                           humidity: weather.humidity, precipProbability: chance, placeName: place.name,
                           timeOfDay: .at(instant, sunrise: weather.displaySunrise, sunset: weather.displaySunset,
                                          isDay: entry.isDay), hemisphere: .at(latitude: place.latitude))
        return Reading(date: instant, temperature: entry.temperature, kind: entry.kind, isDay: entry.isDay,
                       probability: PrecipitationProbability.displayedInteger(chance), orb: orb)
    }
}
