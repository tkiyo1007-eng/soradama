import Foundation

/// App Store への導線を1か所に集約する。
/// 共有カードに描くURLとも同じアプリIDを使い、リンク先の食い違いを防ぐ。
enum AppStoreLinks {
    static let app = URL(string: "https://apps.apple.com/app/id6788443049")!
    static let writeReview = URL(string: "https://apps.apple.com/app/id6788443049?action=write-review")!
}

/// 画像だけで終わっていた共有に、空玉の特徴とクリック可能なリンクを添える。
/// 共有先によって本文が省略される場合に備え、画像内のURL表記は引き続き残す。
enum SoradamaShareContent {
    static var subject: String {
        String(localized: "空を集める天気アプリ「空玉」")
    }

    static var message: String {
        String(localized: "毎日の空を、小さなガラス玉に残せる天気アプリです。")
    }

    /// 共有先で同じ投稿をたどれるようにするハッシュタグ。
    static var hashtag: String {
        String(localized: "#空玉")
    }

    static var messageWithStoreLink: String {
        "\(message) \(hashtag)\n\(AppStoreLinks.app.absoluteString)"
    }

    /// 共有画像の下に描く一言。画像だけが転載されても、URLを打たずに検索で見つけられるようにする。
    static var imageFooter: String {
        String(localized: "App Storeで「空玉」と検索 · \(hashtag)")
    }
}

/// 「今日の空玉」は現在地（先頭ページ）の天気からだけ作られる。
/// 保存した別都市のページにも同じ玉を表示すると、その都市の記録だと誤解されるため、
/// カードを出せる条件を画面から切り離して固定する。
enum TodayOrbCardPolicy {
    static func shouldShow(
        pageID: String,
        primaryPageID: String?,
        hasTodayOrb: Bool
    ) -> Bool {
        hasTodayOrb && pageID == primaryPageID
    }

    /// 連続記録が途切れた後の玉も「最初」と呼ばないよう、全記録数で区別する。
    static func progressMessage(totalOrbCount: Int, streak: Int) -> String {
        if totalOrbCount == 1 {
            return String(localized: "最初の空を集めました")
        }
        if streak > 1 {
            return String(localized: "\(streak)日連続で集めています")
        }
        return String(localized: "今日の空を集めました")
    }
}

/// 記録の少ない間だけ、既存の記録ガイドでカレンダーの育ち方を伝える。
/// 全記録数を使い、月を移動したときに初めての案内へ戻らないようにする。
enum OrbRecordingGuidePresentation: Equatable {
    case empty
    case beginning
    case established

    init(orbCount: Int) {
        switch orbCount {
        case ...0:
            self = .empty
        case 1...3:
            self = .beginning
        default:
            self = .established
        }
    }

    var initiallyExpanded: Bool { self == .empty }

    var title: String {
        switch self {
        case .empty:
            return String(localized: "まだ空玉はありません")
        case .beginning:
            return String(localized: "空玉が集まりはじめました")
        case .established:
            return String(localized: "空玉はいつ残る？")
        }
    }

    var summary: String {
        switch self {
        case .empty:
            return String(localized: "「自分の空」の当日の日別予報が揃った日に、1日1個ずつ残ります。")
        case .beginning:
            return String(localized: "1日1個、当日の日別予報が揃った日の空がカレンダーに並んでいきます。")
        case .established:
            return String(localized: "アプリで自分の空の当日の日別予報が揃ったとき、自動で記録されます。")
        }
    }
}

/// 時間別予報をしばらく読み、先頭に戻ったときだけ閲覧完了とする。
/// 場所の変更やバックグラウンド移行をまたいで閲覧時間を足さない。
struct ForecastReading {
    enum Position { case top, hourly, other }

    private var started: ContinuousClock.Instant?
    private var readHourly = false

    mutating func finished(at position: Position, now: ContinuousClock.Instant = .now) -> Bool {
        if position == .hourly {
            started = started ?? now
            return false
        }
        if let started, now - started >= .seconds(3) { readHourly = true }
        started = nil
        guard position == .top else { return false }
        defer { readHourly = false }
        return readHourly
    }
}

/// コレクションと時間別予報で依頼の上限を共有する。
/// StoreKit側の表示回数制限に加え、アプリ側でも同一バージョン1回・120日間隔に抑える。
struct ReviewPromptPolicy {
    static let minimumStreak = 2
    static let minimumForecastDays = 3
    static let cooldown: TimeInterval = 120 * 24 * 60 * 60

    private static let forecastDaysKey = "soradama.reviewPrompt.forecastDays"
    private static let lastRequestedVersionKey = "soradama.reviewPrompt.lastRequestedVersion"
    private static let lastRequestedDateKey = "soradama.reviewPrompt.lastRequestedDate"

    private let defaults: UserDefaults
    private let currentVersion: String
    private let now: () -> Date

    init(
        defaults: UserDefaults = .standard,
        currentVersion: String = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "unknown",
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.now = now
    }

    /// 端末の暦で数え、日付の逆行や同日の地点切り替えは加算しない。
    /// 端末内に残すのは最後の1日と、3を上限にした日数だけ。
    func recordForecastView() {
        let today = DailyOrb.key(for: now())
        let previous = defaults.dictionary(forKey: Self.forecastDaysKey)
        guard today > (previous?["day"] as? String ?? "") else { return }
        let count = min(Self.minimumForecastDays, max(0, previous?["count"] as? Int ?? 0))
        defaults.set(["day": today, "count": min(Self.minimumForecastDays, count + 1)],
                     forKey: Self.forecastDaysKey)
    }

    func reserveAfterForecast(todayOrb: DailyOrb?) -> Bool {
        let date = now()
        guard let days = defaults.dictionary(forKey: Self.forecastDaysKey),
              days["day"] as? String == DailyOrb.key(for: date),
              days["count"] as? Int == Self.minimumForecastDays else { return false }
        if todayOrb == nil, SolarTerm.on(date) != nil || MoonPhase.on(date) == .fullMoon { return false }
        return reserve(todayOrb: todayOrb, requestDate: date)
    }

    /// 従来のコレクション経由の条件は変更しない。
    @discardableResult
    func reserveIfEligible(todayOrb: DailyOrb?, streak: Int) -> Bool {
        guard let todayOrb, streak >= Self.minimumStreak else { return false }
        return reserve(todayOrb: todayOrb, requestDate: now())
    }

    private func reserve(todayOrb: DailyOrb?, requestDate: Date) -> Bool {
        if let todayOrb, todayOrb.isMilestone || todayOrb.isSpecialDay { return false }
        guard defaults.string(forKey: Self.lastRequestedVersionKey) != currentVersion else {
            return false
        }

        if let previousDate = defaults.object(forKey: Self.lastRequestedDateKey) as? Date,
           requestDate.timeIntervalSince(previousDate) < Self.cooldown {
            // 端末時計が巻き戻った場合も負の経過時間になるため、保守的に抑止される。
            return false
        }

        defaults.set(currentVersion, forKey: Self.lastRequestedVersionKey)
        defaults.set(requestDate, forKey: Self.lastRequestedDateKey)
        return true
    }
}
