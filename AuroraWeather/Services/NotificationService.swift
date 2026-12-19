import Foundation
import UserNotifications
import Observation

/// 通知とホームで同じ予報区間を使う。保存するのは測位失敗による停止状態だけ。
@MainActor @Observable
final class RainAlertPlan {
    static let shared = RainAlertPlan(defaults: .standard)
    private static let pauseKey = "aurora.rainPausedForLocation"
    private let defaults: UserDefaults?
    private(set) var paused: Bool
    private(set) var window: Window?
    private(set) var revision = UUID()
    private(set) var morningRevision = UUID()

    func updateMorning(_ weather: WeatherBundle?, placeName: String) {
        morningRevision = UUID()
        guard let defaults, defaults.bool(forKey: "aurora.morningAlerts") else { return }
        guard !paused, let weather else {
            NotificationService().cancelMorningUmbrella()
            return
        }
        NotificationService().scheduleMorningUmbrella(for: weather, placeName: placeName)
    }

    func canRefreshMorning(since revision: UUID) -> Bool {
        !paused && revision == morningRevision
    }

    func refreshMorningUnits(_ units: UnitSystem, home: @escaping () -> (WeatherBundle, String)?) {
        guard !paused, let defaults, defaults.bool(forKey: "aurora.morningAlerts") else { return }
        let revision = morningRevision
        Task {
            let center = UNUserNotificationCenter.current()
            let requests = await center.pendingNotificationRequests()
            // 予約を読む間に地点・設定・予報が変わっていれば、後の操作を優先する。
            guard canRefreshMorning(since: revision), defaults.bool(forKey: "aurora.morningAlerts"),
                  SharedStore.units() == units, let (weather, name) = home(),
                  let pending = requests.first(where: { $0.identifier == NotificationService.morningAlertID }),
                  let replacement = NotificationService.replacingMorningUnits(
                    in: pending, weather: weather, placeName: name, units: units, now: .now, calendar: .current
                  ) else { return }
            // 同じ ID で差し替える。既存の雨の案内は先に取り消さない。
            try? await center.add(replacement)
        }
    }

    struct Window: Equatable {
        let start: Date
        let end: Date
        let probability: Int
        let zone: TimeZone
        let changedAt: Date?

        func range(relativeTo now: Date) -> String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            func label(_ date: Date, relativeTo reference: Date) -> String {
                let clock = date.timeLabel(in: zone)
                let offset = ForecastTimeLabels.repeatedTimeOffset(date, among: [start, end], in: zone)
                let time = offset.map { "\(clock) (\($0))" } ?? clock
                return calendar.isDate(date, inSameDayAs: reference) ? time : "\(date.monthDayLabel(in: zone)) \(time)"
            }
            return String(localized: "\(label(start, relativeTo: now))〜\(label(end, relativeTo: start))")
        }
    }

    // Isolated previews and tests use nil and never access the notification center.
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        paused = defaults?.bool(forKey: Self.pauseKey) ?? false
        // 1.8.22 で雨通知を停止中だった場合は、旧版で残った朝の予約も取り消す。
        if paused && defaults != nil { NotificationService().cancelMorningUmbrella() }
    }

    func pause() {
        paused = true
        defaults?.set(true, forKey: Self.pauseKey)
        morningRevision = UUID()
        if defaults != nil { NotificationService().cancelMorningUmbrella() }
        cancel()
    }

    func confirmLocation() {
        guard paused else { return }
        paused = false
        morningRevision = UUID()
        defaults?.removeObject(forKey: Self.pauseKey)
        revision = UUID()
    }

    func cancel() {
        revision = UUID()
        window = nil
        if defaults != nil { NotificationService().cancel() }
    }

    func update(_ weather: WeatherBundle?, placeName: String, now: Date = .now) {
        // 別のウインドウで通知がオフになった場合も再予約しない。
        guard !paused, defaults?.bool(forKey: "aurora.rainAlerts") != false else { return }
        guard let weather, let candidate = NotificationService.rainCandidate(hours: weather.hours, now: now) else {
            cancel()
            return
        }
        // 通知時刻を過ぎて次の時間帯に進んだだけなら「予報が変わった」と表示しない。
        let changed = window.map { $0.start > now.addingTimeInterval(1800) && $0.start != candidate.start } ?? false
        let next = Window(start: candidate.start, end: candidate.hour.date,
                          probability: Int(candidate.probability), zone: weather.timeZone,
                          changedAt: changed ? now : nil)
        revision = UUID()
        window = next
        if defaults != nil { NotificationService().scheduleRainAlert(next, placeName: placeName) }
    }
}


/// 降水確率が高い時間帯をローカル通知で知らせるサービス。
/// アプリが天気を取得したタイミングで、12時間以内の降水を検出して予約する。
struct NotificationService {
    static let rainAlertID = "soradama.rainAlert"

    /// 設定や通知センターに触れず、通知に使える予報を選ぶ。
    static func rainCandidate(hours: [HourForecast], now: Date) -> (hour: HourForecast, probability: Double, start: Date)? {
        // A duplicate time is ambiguous even if only one entry has a valid value.
        for hour in HourForecast.orderedUnique(hours) {
            let start = hour.date.addingTimeInterval(-3600)
            guard start > now.addingTimeInterval(30 * 60), start < now.addingTimeInterval(12 * 3600) else { continue }
            guard let probability = PrecipitationProbability.valid(hour.precipitationProbability), probability >= 50 else { continue }
            return (hour, probability, start)
        }
        return nil
    }

    /// 欠測が混じる予報を「傘なしで大丈夫」と断定しない。
    static func morningProbability(hours: [HourForecast], from start: Date, through end: Date) -> Double? {
        PrecipitationProbability.completeMaximum(hours: hours, from: start, until: end)
    }

    func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let granted = try? await center.requestAuthorization(options: [.alert, .sound])
        return granted ?? false
    }

    /// 12時間以内に降水確率50%以上の時間帯があれば、その約30分前に通知を予約する。
    /// 既存の予約は毎回入れ替える(予報の更新に追従)。
    ///
    /// 判定は降水確率のみで行う(天気種別と組み合わせない)。日本近域では天気種別が
    /// 気象庁モデル、降水確率が補完用のグローバルモデルという別ソースから来るため、
    /// 両方が同時に「雨」を示すことを要求すると、モデル間の見解の差で条件を満たせず
    /// 通知が飛ばないことがある(傘指数と同じ原因の不具合)。
    func scheduleRainAlert(_ window: RainAlertPlan.Window, placeName: String) {
        let center = UNUserNotificationCenter.current()
        let now = Date()
        let fireDate = window.start.addingTimeInterval(-30 * 60)
        guard fireDate > now else {
            cancel()
            return
        }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "\(placeName)の降水確率は\(window.probability)%")
        content.body = String(localized: "\(window.range(relativeTo: fireDate))に雨や雪の可能性があります。")
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: fireDate.timeIntervalSince(now),
            repeats: false
        )
        center.add(UNNotificationRequest(identifier: Self.rainAlertID, content: content, trigger: trigger))
    }

    func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.rainAlertID])
    }

    // MARK: - 朝の傘予報

    static let morningAlertID = "soradama.morningUmbrella"

    struct MorningForecast {
        let fireDate: Date
        let peak: PrecipitationProbability.Peak
        let firstRain: Date?
        let firstSnow: Date?
        let temperatures: (morning: Double, evening: Double)?
        var probability: Double { peak.probability }

        func message(place: String, calendar: Calendar, units: UnitSystem) -> (title: String, body: String) {
            let zone = calendar.timeZone
            let title: String
            let detail: String
            if let snow = firstSnow, let rain = firstRain {
                title = String(localized: "雨と雪の予報です")
                let a = ForecastTimeLabels.time(min(snow, rain), in: zone)
                let b = ForecastTimeLabels.time(max(snow, rain), in: zone)
                detail = snow < rain ? String(localized: "\(a)ごろに雪、\(b)ごろに雨。")
                                     : String(localized: "\(a)ごろに雨、\(b)ごろに雪。")
            } else if let snow = firstSnow {
                title = String(localized: "雪の予報です")
                detail = String(localized: "\(ForecastTimeLabels.time(snow, in: zone))ごろは雪の見込み。")
            } else if let rain = firstRain {
                title = String(localized: "☔️ 今日は傘の出番です")
                detail = String(localized: "\(ForecastTimeLabels.time(rain, in: zone))ごろは雨の見込み。")
            } else if probability >= 30 {
                title = probability >= 50 ? String(localized: "☔️ 今日は傘の出番です")
                                         : String(localized: "🌂 折りたたみ傘があると安心")
                let a = ForecastTimeLabels.time(peak.firstInterval.start, in: zone)
                let b = ForecastTimeLabels.time(peak.firstInterval.end, in: zone)
                detail = String(localized: "降水確率が高いのは\(a)〜\(b)。")
            } else {
                title = String(localized: "今日は降水確率が低めです")
                detail = ""
            }
            let maximum = Int(probability.rounded())
            let summary = String(localized: "\(place)の降水確率は、端末時刻の7時から19時まで最大\(maximum)%です。")
            var lines = [detail, summary]
            if let temperatures,
               let morning = units.roundedTemperature(temperatures.morning),
               let evening = units.roundedTemperature(temperatures.evening) {
                let start = "\(morning)\(units.suffix)"
                let end = "\(evening)\(units.suffix)"
                lines.append(String(localized: "8時は\(start)、18時は\(end)。"))
            }
            return (title, lines.filter { !$0.isEmpty }.joined(separator: " "))
        }
    }

    static func morningForecast(for weather: WeatherBundle, now: Date, calendar: Calendar) -> MorningForecast? {
        guard let fire = calendar.nextDate(after: now, matching: DateComponents(hour: 7, minute: 0),
                                           matchingPolicy: .nextTime),
              let end = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: fire)
        else { return nil }
        let hours = weather.hours + weather.additionalMorningHours
        guard let peak = PrecipitationProbability.peak(hours: hours, from: fire, until: end) else { return nil }
        // 天気コードはその時刻、降水確率はその直前の1時間。19時の天気は含めない。
        let daytime = HourForecast.orderedUnique(hours).filter { fire <= $0.date && $0.date < end }
        // 朝の通知は端末時刻、外出予報は地点時刻。両方の時計が一致する日だけ気温を添える。
        func temperature(at hour: Int) -> Double? {
            guard let zone = TimeZone(identifier: weather.timeZoneID),
                  let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: fire, matchingPolicy: .strict),
                  zone.secondsFromGMT(for: date) == calendar.timeZone.secondsFromGMT(for: date)
            else { return nil }
            return daytime.first { $0.date == date && $0.usableForOuting }?.temperature
        }
        let temperatures: (morning: Double, evening: Double)?
        if let morning = temperature(at: 8), let evening = temperature(at: 18) {
            temperatures = (morning, evening)
        } else {
            temperatures = nil
        }
        return MorningForecast(fireDate: fire, peak: peak,
                               firstRain: daytime.first { !$0.kind.isDry && $0.kind != .snow }?.date,
                               firstSnow: daytime.first { $0.kind == .snow }?.date,
                               temperatures: temperatures)
    }

    static func canScheduleMorning(_ weather: WeatherBundle, now: Date) -> Bool {
        weather.canDisplay(at: now) && now.timeIntervalSince(weather.fetchedAt) < 3600
    }

    /// 予約済みの予報と一致するときだけ、本文の気温を換算する。配信時刻や雨の案内は変えない。
    static func replacingMorningUnits(in pending: UNNotificationRequest, weather: WeatherBundle, placeName: String,
                                      units: UnitSystem, now: Date, calendar: Calendar) -> UNNotificationRequest? {
        guard pending.identifier == morningAlertID,
              let trigger = pending.trigger as? UNCalendarNotificationTrigger, !trigger.repeats,
              canScheduleMorning(weather, now: now),
              let forecast = morningForecast(for: weather, now: now, calendar: calendar), forecast.temperatures != nil,
              calendar.date(from: trigger.dateComponents) == forecast.fireDate else { return nil }
        let previous = forecast.message(place: placeName, calendar: calendar,
                                        units: units == .celsius ? .fahrenheit : .celsius)
        guard pending.content.title == previous.title, pending.content.body == previous.body,
              let content = pending.content.mutableCopy() as? UNMutableNotificationContent else { return nil }
        content.body = forecast.message(place: placeName, calendar: calendar, units: units).body
        return UNNotificationRequest(identifier: morningAlertID, content: content, trigger: trigger)
    }

    fileprivate func scheduleMorningUmbrella(for weather: WeatherBundle, placeName: String) {
        let center = UNUserNotificationCenter.current()
        cancelMorningUmbrella()
        let calendar = Calendar.current
        let now = Date()
        guard Self.canScheduleMorning(weather, now: now),
              let forecast = Self.morningForecast(for: weather, now: now, calendar: calendar) else { return }
        let fireDate = forecast.fireDate
        let message = forecast.message(place: placeName, calendar: calendar, units: SharedStore.units())
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.sound = .default

        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.morningAlertID, content: content, trigger: trigger))
    }

    func cancelMorningUmbrella() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.morningAlertID])
    }

    // MARK: - 連続記録リマインド

    static let streakReminderID = "soradama.streakReminder"

    /// 連続記録が途切れそうな夜(翌日の20時)にそっと知らせる。
    /// 翌日アプリを開けば予約は入れ替わって鳴らない。開かなかった日だけ届く仕組み。
    func scheduleStreakReminder(streak: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.streakReminderID])
        // 続ける動機が生まれるのは数日続いてから
        guard streak >= 3 else { return }

        let calendar = Calendar.current
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()),
              let fireDate = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: tomorrow) else { return }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "🔮 連続\(streak)日の記録が今日で途切れそうです")
        content.body = String(localized: "アプリを開いて「自分の空」の天気を確認しましょう。")
        content.sound = .default

        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.streakReminderID, content: content, trigger: trigger))
    }

    func cancelStreakReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.streakReminderID])
    }
}
