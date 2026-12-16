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
    }

    func pause() {
        paused = true
        defaults?.set(true, forKey: Self.pauseKey)
        cancel()
    }

    func confirmLocation() {
        guard paused else { return }
        paused = false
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

    static func morningForecast(for weather: WeatherBundle, now: Date, calendar: Calendar) -> (fireDate: Date, probability: Double)? {
        guard let fireDate = calendar.nextDate(
            after: now,
            matching: DateComponents(hour: 7, minute: 0),
            matchingPolicy: .nextTime
        ) else { return nil }

        // 通知が鳴る朝7時から日中12時間ぶんの最大降水確率で判定する
        let windowEnd = fireDate.addingTimeInterval(12 * 3600)
        let hours = weather.hours + weather.additionalMorningHours
        guard let probability = morningProbability(hours: hours, from: fireDate, through: windowEnd) else { return nil }
        return (fireDate, probability)
    }

    /// 次の朝7時に、その日の傘の要否を届ける。
    /// 予約はアプリを開いた時点の予報に基づく(開くたびに入れ替わる)。
    func scheduleMorningUmbrella(for weather: WeatherBundle, placeName: String) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.morningAlertID])
        let calendar = Calendar.current
        guard let (fireDate, probability) = Self.morningForecast(for: weather, now: Date(), calendar: calendar) else { return }

        let content = UNMutableNotificationContent()
        switch probability {
        case 50...:
            content.title = String(localized: "☔️ 今日は傘の出番です")
            content.body = String(localized: "\(placeName)の降水確率は、端末時刻の7時から19時まで最大\(Int(probability))%。傘を持ってお出かけください。")
        case 30..<50:
            content.title = String(localized: "🌂 折りたたみ傘があると安心")
            content.body = String(localized: "\(placeName)の降水確率は、端末時刻の7時から19時まで最大\(Int(probability))%です。")
        default:
            content.title = String(localized: "☀️ 今日は傘なしで大丈夫そう")
            content.body = String(localized: "\(placeName)の降水確率は、端末時刻の7時から19時まで最大\(Int(probability))%。よい一日を！")
        }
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
