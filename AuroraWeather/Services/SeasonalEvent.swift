import Foundation

/// 期間限定の季節演出。開催年を固定し、翌年以降に自動で繰り返さない。
/// 保存済みの空玉や天気の意味には触れず、表示だけを切り替える。
enum SeasonalEvent: String, Equatable {
    /// 2026年10月1日〜10月31日(端末ローカル日付)。11月1日に通常へ戻る。
    case halloween2026

    /// 渡された時刻・Calendarのタイムゾーンで、グレゴリオ暦の日付として判定する。
    /// 和暦・仏暦の端末でも同じ期間になるよう、暦法はグレゴリオ暦に揃える。
    static func active(at date: Date, calendar: Calendar = .current) -> SeasonalEvent? {
        let parts = gregorian(matching: calendar).dateComponents([.year, .month], from: date)
        return parts.year == 2026 && parts.month == 10 ? .halloween2026 : nil
    }

    /// 季節の飾りを付けてよい空玉か。開催中の「今日」に記録された玉だけを対象にし、
    /// ずかんの見本(2000年の日付)や期間中の過去の記録を期間の獲得物として扱わない。
    static func decoratesOrb(dateKey: String, at date: Date, calendar: Calendar = .current) -> Bool {
        guard active(at: date, calendar: calendar) != nil else { return false }
        return dateKey == dayKey(for: date, calendar: calendar)
    }

    /// `DailyOrb.key(for:)` と同じ yyyy-MM-dd 形式の日付キー。
    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let components = gregorian(matching: calendar).dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    private static func gregorian(matching calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }
}

/// 画面が参照する季節演出の状態。ContentView が現在時刻から作り、環境値で配る。
/// 既定値は「開催なし」なので、プレビューや壁紙の書き出しには演出が混ざらない。
struct SeasonalContext: Equatable {
    let event: SeasonalEvent?
    /// 飾りを付ける空玉の日付キー(今日)。
    let todayKey: String
    var winterScene: WinterDayScene?
    var isWinterHome: Bool { winterScene != nil }

    /// Use the same cold range as the glass's icy tint. The December theme and forecast stay available at warm places.
    func usesWinterScenery(for weather: WeatherBundle) -> Bool {
        isWinterHome && (weather.kind == .snow || weather.temperature < 5)
    }

    func winterOrbScene(for weather: WeatherBundle) -> WinterDayScene? {
        guard usesWinterScenery(for: weather), let winterScene else { return nil }
        let sky = ForecastOrbAppearance(weather: weather)
        return winterScene.matches(sky.kind, at: sky.timeOfDay) ? winterScene : nil
    }

    static var japanCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }

    static func nextRefresh(after now: Date, localCalendar: Calendar) -> Date? {
        let japan = japanCalendar
        let seasonInterval: Calendar.Component = WinterDayScene(on: now, calendar: japan) == nil ? .month : .day
        guard let localMidnight = localCalendar.dateInterval(of: .day, for: now)?.end,
              let seasonChange = japan.dateInterval(of: seasonInterval, for: now)?.end else { return nil }
        return min(localMidnight, seasonChange)
    }

    static let none = SeasonalContext(event: nil, todayKey: "")

    static func live(now: Date, calendar: Calendar = .current) -> SeasonalContext {
        SeasonalContext(
            event: SeasonalEvent.active(at: now, calendar: calendar),
            todayKey: SeasonalEvent.dayKey(for: now, calendar: calendar),
            winterScene: WinterDayScene(on: now, calendar: japanCalendar)
        )
    }

    var isNovemberAccent: Bool { todayKey.hasPrefix("2026-11-") }
    var isHalloween: Bool { event == .halloween2026 }

    func decorates(_ orb: DailyOrb) -> Bool {
        decoration(for: orb) != nil
    }

    /// その玉に付ける季節の飾り。開催中の今日の玉だけ、開催中の行事を返す。
    func decoration(for orb: DailyOrb) -> SeasonalEvent? {
        orb.dateKey == todayKey ? event : nil
    }
}

enum WinterDayScene: String {
    case frost = "DecemberFrostWindow"
    case lake = "DecemberPrismLake"
    case windowLight = "DecemberRimeWindow"
    case birch = "DecemberBirchSunlight"

    init?(on date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard parts.year == 2026, parts.month == 12, let day = parts.day else { return nil }
        let scenes: [Self] = [.frost, .lake, .windowLight, .birch]
        self = scenes[(day - 1) % scenes.count]
    }

    func matches(_ kind: WeatherKind, at time: TimeOfDay) -> Bool {
        // Only the lake also has a photograph in first light.
        kind == .clear && (time == .day || (self == .lake && time == .dawn))
    }
}
