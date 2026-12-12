import Foundation
import Observation

/// 空玉が生まれた季節。同じ晴れでも季節ごとに玉の質感が変わる。
/// 日付から決まるので、過去に記録した玉にもさかのぼって反映される。
enum Season: String, Codable, CaseIterable {
    case spring, summer, autumn, winter

    var label: String {
        switch self {
        case .spring: return String(localized: "春")
        case .summer: return String(localized: "夏")
        case .autumn: return String(localized: "秋")
        case .winter: return String(localized: "冬")
        }
    }

    /// その季節の空を一言で表したもの(ずかん用)
    var skyName: String {
        switch self {
        case .spring: return String(localized: "霞の空")
        case .summer: return String(localized: "入道雲の空")
        case .autumn: return String(localized: "高く澄んだ空")
        case .winter: return String(localized: "凛と冴えた空")
        }
    }

    static func of(month: Int, hemisphere: Hemisphere = .northern) -> Season {
        let northernSeason: Season
        switch month {
        case 3...5:   northernSeason = .spring
        case 6...8:   northernSeason = .summer
        case 9...11:  northernSeason = .autumn
        default:      northernSeason = .winter
        }

        guard hemisphere == .southern else { return northernSeason }
        return northernSeason.opposite
    }

    /// 緯度から現地の季節を決める。緯度0度と不正値は、
    /// 旧バージョンとの互換性を保つため北半球として扱う。
    static func of(month: Int, latitude: Double?) -> Season {
        of(month: month, hemisphere: Hemisphere.at(latitude: latitude))
    }

    private var opposite: Season {
        switch self {
        case .spring: return .autumn
        case .summer: return .winter
        case .autumn: return .spring
        case .winter: return .summer
        }
    }
}

/// 季節の視覚表現に使う半球。
/// 空玉には正確な座標を保存せず、季節を反転するための最小情報だけを残す。
enum Hemisphere: String, Codable, CaseIterable {
    case northern
    case southern

    static func at(latitude: Double?) -> Hemisphere {
        guard let latitude,
              latitude.isFinite,
              (-90.0...90.0).contains(latitude) else {
            return .northern
        }
        return latitude < 0 ? .southern : .northern
    }
}

/// 空玉が生まれた時間帯。同じ天気でも朝焼け・夕暮れ・夜で表情が変わる。
enum TimeOfDay: String, Codable, CaseIterable {
    case dawn, day, dusk, night

    var label: String {
        switch self {
        case .dawn:  return String(localized: "朝焼け")
        case .day:   return String(localized: "昼")
        case .dusk:  return String(localized: "夕暮れ")
        case .night: return String(localized: "夜")
        }
    }

    /// ずかんのマジックアワー枠に出す名前。
    /// 「\(label)の空」と組み立てると、月の見出し(「2026年8月の空」)と
    /// 同じキーを共有してしまい、英語で "The sky over Dawn" と不自然になる。
    /// 時間帯には時間帯の言い回しが要るので、独立したキーとして持つ。
    var skyLabel: String {
        switch self {
        case .dawn:  return String(localized: "朝焼けの空")
        case .day:   return String(localized: "昼の空")
        case .dusk:  return String(localized: "夕暮れの空")
        case .night: return String(localized: "夜の空")
        }
    }

    /// 日の出・日の入りの前後1時間をマジックアワーとして朝焼け/夕暮れに割り当てる
    /// (空の背景グラデーションと同じ考え方)
    static func at(_ date: Date, sunrise: Date?, sunset: Date?, isDay: Bool) -> TimeOfDay {
        let magicHour: TimeInterval = 3600
        if let sunrise, abs(date.timeIntervalSince(sunrise)) <= magicHour { return .dawn }
        if let sunset, abs(date.timeIntervalSince(sunset)) <= magicHour { return .dusk }
        return isDay ? .day : .night
    }
}

/// 空玉ずかんの1マスにあたる「空模様」。天気と時間帯の組み合わせで決まる。
struct SkyVariant: Hashable, Identifiable {
    let kind: WeatherKind
    let timeOfDay: TimeOfDay

    var id: String { "\(kind.rawValue)-\(timeOfDay.rawValue)" }

    /// ずかんに並べる16マス(天気8種 × 昼夜)。
    /// 朝焼け・夕暮れの玉は「マジックアワー」として別枠で扱う。
    static let zukanEntries: [SkyVariant] = TimeOfDay.allCases
        .filter { $0 == .day || $0 == .night }
        .flatMap { time in WeatherKind.allCases.map { SkyVariant(kind: $0, timeOfDay: time) } }

    /// 図鑑の16マスだけを数える。朝焼け・夕暮れは別枠なので進捗へ加えない。
    static func zukanCollectedCount(in collected: Set<SkyVariant>) -> Int {
        zukanEntries.lazy.filter { collected.contains($0) }.count
    }

    var label: String {
        // 連結すると翻訳対象にならず「夜のPartly cloudy」と混ざる。
        // 補間を含む1つのキーにして、英語では "Partly cloudy at night" と訳す。
        timeOfDay == .day ? kind.label : String(localized: "夜の\(kind.label)")
    }

    private var landscapeFamily: String {
        let family: String
        switch kind {
        case .clear:
            switch timeOfDay {
            case .day: return "Clear"
            case .night: return "Night"
            case .dawn, .dusk: return "Twilight"
            }
        case .partlyCloudy: family = "Fair"
        case .cloudy: family = "Cloud"
        case .fog: family = "Fog"
        case .drizzle: family = "Drizzle"
        case .rain: family = "Rain"
        case .snow: family = "Snow"
        case .thunderstorm: family = "Storm"
        }
        return timeOfDay == .night ? family + "Night" : family
    }

    func landscapeName(for dateKey: String?, useAlternate: Bool = false) -> String {
        // Interpret the stored day in UTC so travel and daylight saving cannot change the glass.
        let dayFormat = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
        let date = dateKey.flatMap { try? dayFormat.parse($0) }
        let day = date.map { Int($0.timeIntervalSince1970 / 86_400) }
        return landscapeName(on: day, useAlternate: useAlternate)
    }

    fileprivate func landscapeName(on day: Int?, useAlternate: Bool = false) -> String {
        guard let day else { return landscapeName(at: 0) }
        let phase = timeOfDay == .dawn ? 1 : 0
        let offset = useAlternate ? 1 : 0
        return landscapeName(at: (day % 3 + phase + offset + 3) % 3)
    }

    fileprivate func landscapeName(at index: Int) -> String {
        let suffix = ["", "B", "C"][index]
        return "Orb\(landscapeFamily)\(suffix)Landscape"
    }
}

/// Full-width home photographs with the glass already in the scene.
enum HomeForecastPanorama: String {
    case snowRiver = "HomeSnowRiver"
    case rainBridge = "HomeRainBridge"

    init?(kind: WeatherKind, timeOfDay: TimeOfDay) {
        switch (kind, timeOfDay) {
        case (.snow, .day): self = .snowRiver
        case (.rain, .night): self = .rainBridge
        default: return nil
        }
    }
}

/// ホームの玉は、選んだ地点の予報だけから描く。日別の収集記録は参照しない。
struct ForecastOrbAppearance: Equatable {
    enum Artwork: Equatable {
        case glass(String)
        case panorama(HomeForecastPanorama)
    }

    let kind: WeatherKind
    let timeOfDay: TimeOfDay
    let artwork: Artwork

    init(weather: WeatherBundle) {
        kind = weather.kind
        let target = weather.fetchedAt
        var light: TimeOfDay = weather.isDay ? .day : .night
        var day: Int?
        if target.timeIntervalSinceReferenceDate.isFinite, let zone = TimeZone(identifier: weather.timeZoneID) {
            // A civil day at the forecast location, including its UTC offset at the target instant.
            let localSeconds = target.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: target))
            day = Int(exactly: floor(localSeconds / 86_400))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            if weather.isDay, weather.sunrise.timeIntervalSinceReferenceDate.isFinite,
               weather.sunset.timeIntervalSinceReferenceDate.isFinite, weather.sunrise < weather.sunset,
               weather.sunrise <= target, target <= weather.sunset,
               calendar.isDate(weather.sunrise, inSameDayAs: target),
               calendar.isDate(weather.sunset, inSameDayAs: target) {
                light = TimeOfDay.at(target, sunrise: weather.sunrise, sunset: weather.sunset, isDay: true)
            }
        }
        timeOfDay = light
        let sky = SkyVariant(kind: kind, timeOfDay: light)
        if let day, let panorama = HomeForecastPanorama(kind: kind, timeOfDay: light) {
            let index = (day % 4 + 4) % 4
            artwork = index == 3 ? .panorama(panorama) : .glass(sky.landscapeName(at: index))
        } else {
            artwork = .glass(sky.landscapeName(on: day))
        }
    }
}

/// 1日ぶんの空が結晶化した「空玉」。
/// その日の代表的な天気・気温・湿度から玉の見た目が決まる。
struct DailyOrb: Codable, Identifiable, Equatable {
    /// ローカル日付キー("2026-07-20")。1日1玉。
    let dateKey: String
    let kind: WeatherKind
    let tempMax: Double
    let tempMin: Double
    let humidity: Double
    let precipProbability: Double?
    let placeName: String
    /// 節目の日(雷雨・連続記録の区切り・図鑑コンプリート)は、
    /// 玉が多面体クリスタルとして表示される特別版になる。
    /// 既存保存データに存在しないフィールドなので、デコード時のために既定値を持たせる。
    var isMilestone: Bool = false
    /// 玉が記録された時間帯。1.4.0 で追加したため、それ以前のデータは「昼」として扱う。
    var timeOfDay: TimeOfDay = .day
    /// 季節の見た目を現地化するための半球情報。
    /// 1.8.0 より前の空玉は日本向けだったため、北半球として扱う。
    var hemisphere: Hemisphere = .northern

    /// Only stored when the date-based photograph would repeat the last collected landscape.
    var usesAlternateLandscape: Bool?

    enum CodingKeys: String, CodingKey {
        case usesAlternateLandscape
        case dateKey
        case kind
        case tempMax
        case tempMin
        case humidity
        case precipProbability
        case placeName
        case isMilestone
        case timeOfDay
        case hemisphere
    }

    init(
        dateKey: String,
        kind: WeatherKind,
        tempMax: Double,
        tempMin: Double,
        humidity: Double,
        precipProbability: Double?,
        placeName: String,
        isMilestone: Bool = false,
        timeOfDay: TimeOfDay = .day,
        hemisphere: Hemisphere = .northern
    ) {
        self.dateKey = dateKey
        self.kind = kind
        self.tempMax = tempMax
        self.tempMin = tempMin
        self.humidity = humidity
        self.precipProbability = precipProbability
        self.placeName = placeName
        self.isMilestone = isMilestone
        self.timeOfDay = timeOfDay
        self.hemisphere = hemisphere
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        usesAlternateLandscape = try container.decodeIfPresent(Bool.self, forKey: .usesAlternateLandscape)
        dateKey = try container.decode(String.self, forKey: .dateKey)
        kind = try container.decode(WeatherKind.self, forKey: .kind)
        tempMax = try container.decode(Double.self, forKey: .tempMax)
        tempMin = try container.decode(Double.self, forKey: .tempMin)
        humidity = try container.decode(Double.self, forKey: .humidity)
        precipProbability = try container.decodeIfPresent(Double.self, forKey: .precipProbability)
        placeName = try container.decode(String.self, forKey: .placeName)
        isMilestone = try container.decodeIfPresent(Bool.self, forKey: .isMilestone) ?? false
        timeOfDay = try container.decodeIfPresent(TimeOfDay.self, forKey: .timeOfDay) ?? .day
        hemisphere = try container.decodeIfPresent(Hemisphere.self, forKey: .hemisphere) ?? .northern
    }

    var id: String { dateKey }

    var landscapeName: String {
        SkyVariant(kind: kind, timeOfDay: timeOfDay)
            .landscapeName(for: dateKey, useAlternate: usesAlternateLandscape == true)
    }

    var date: Date? { Self.keyFormatter.date(from: dateKey) }

    /// 玉が生まれた季節。日付と記録地の半球から決まる。
    /// 二十四節気と月相は日本文化・天文要素として別に計算する。
    var season: Season {
        guard let date else { return .spring }
        return Season.of(
            month: Calendar.current.component(.month, from: date),
            hemisphere: hemisphere
        )
    }

    /// その日が二十四節気にあたるなら、その節気。過去の玉にもさかのぼって効く。
    var solarTerm: SolarTerm? {
        guard let date else { return nil }
        return SolarTerm.on(date)
    }

    /// 月がどれだけ満ちているか(0 = 新月、1 = 満月)。玉に描く形はこの連続値を使う。
    var moonIllumination: Double? {
        guard let date, timeOfDay == .night else { return nil }
        let evening = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: date) ?? date
        return MoonPhase.illumination(at: evening)
    }

    /// その日の月相。夜の玉にだけ意味を持つ。
    /// 日付キーは 0 時を指すが、月は夜に見るものなので 21 時基準で判定する。
    var moonPhase: MoonPhase? {
        guard let date, timeOfDay == .night else { return nil }
        let evening = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: date) ?? date
        return MoonPhase.on(evening)
    }

    /// 節気の日・満月の夜は、それだけで特別な一日として扱う
    var isSpecialDay: Bool {
        solarTerm != nil || moonPhase == .fullMoon
    }

    static let keyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        return formatter
    }()

    static func key(for date: Date) -> String {
        // static formatter は初期化時の TZ を持ち続けるため、旅行等で
        // 端末の TZ が変わっても追随するよう毎回設定し直す
        keyFormatter.timeZone = .current
        return keyFormatter.string(from: date)
    }
}

/// 決定的な擬似乱数(フレーム間・プロセス間で同じ並びを得るため)
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &+ 0x9E3779B97F4A7C15
    }

    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        let value = (state >> 33) & 0x7FFFFFFF
        return Double(value) / Double(0x7FFFFFFF)
    }
}

/// `String.hashValue` はプロセス起動ごとにシードが変わり安定しないため
/// (ハッシュフラッディング対策)、「同じ日は同じ模様・同じセリフ」という
/// 空玉の設計を満たすには使えない。アプリの再起動をまたいでも同じ値になる
/// FNV-1a による安定したハッシュを代わりに使う。
func stableSeed(for string: String) -> UInt64 {
    var hash: UInt64 = 0xcbf29ce484222325
    for byte in string.utf8 {
        hash ^= UInt64(byte)
        hash = hash &* 0x100000001b3
    }
    return hash
}

/// 今日の玉を記録した結果。獲得演出の出し分けに使う。
struct OrbRecordResult: Equatable {
    /// 今日はじめての記録か(上書き更新なら false)
    let isFirstToday: Bool
    /// 今日を含む連続日数
    let streak: Int
    /// 今日の玉がクリスタル(節目)か
    let isMilestone: Bool
    /// この記録で図鑑に新しい種類が加わったか
    let isNewKind: Bool
    /// その日が二十四節気にあたる場合の節気
    var solarTerm: SolarTerm? = nil
    /// 満月の夜だった場合に true
    var isFullMoon: Bool = false
}

/// 天気取得の成功と、空玉の記録成功を区別する。待機時は保存値を変えない。
enum OrbRecordOutcome: Equatable {
    case recorded(OrbRecordResult)
    case waitingForDailyForecast(hasExistingOrb: Bool)

    var recordedResult: OrbRecordResult? {
        guard case let .recorded(result) = self else { return nil }
        return result
    }
}

/// 空玉のローカル保存。1年でも365件程度なので UserDefaults の JSON で十分。
/// アプリ本体の UserDefaults に加えて App Group にも書き込み、
/// ウィジェットからも今日の玉を表示できるようにする。
@Observable
final class OrbStore {
    static let shared = OrbStore()

    private static let storageKey = "soradama.dailyOrbs"
    private(set) var orbs: [String: DailyOrb]
    /// 復元のプレビュー後に新しい空玉が記録されたことを検出する世代番号。
    private(set) var revision: UInt64 = 0

    private static var defaultStores: [UserDefaults] {
        var result: [UserDefaults] = [.standard]
        if let shared = UserDefaults(suiteName: SharedStore.appGroupID) {
            result.append(shared)
        }
        return result
    }

    private let stores: [UserDefaults]

    /// A fresh reader lets extensions observe writes from the app process.
    convenience init() {
        self.init(stores: Self.defaultStores)
    }

    /// テストは固有の一時suiteを注入し、実App Groupやsingletonへ触れない。
    /// 通常のsharedは従来の保存先をそのまま使う。
    init(stores: [UserDefaults]) {
        self.stores = stores
        // 既存ユーザーのデータはアプリ側の UserDefaults にだけあるため、
        // 両方のストアを読んでマージする(ウィジェット側では App Group のみにある)
        var merged: [String: DailyOrb] = [:]
        for store in stores.reversed() {
            if let data = store.data(forKey: Self.storageKey),
               let decoded = try? JSONDecoder().decode([String: DailyOrb].self, from: data) {
                merged.merge(decoded) { _, new in new }
            }
        }
        orbs = merged
    }

    #if DEBUG
    /// 旧版の記録を含む画面テスト専用。永続化先を持たない。
    convenience init(qaLegacyOrb: DailyOrb) {
        self.init(stores: [])
        orbs = [qaLegacyOrb.dateKey: qaLegacyOrb]
    }
    #endif

    /// 連続記録日数がこの節目に達したとき、その日の玉がクリスタルになる。
    private static let milestoneStreaks: Set<Int> = [7, 14, 30, 50, 100, 200, 365]

    /// 今日の玉を記録(同じ日は最新の取得内容で上書き)。
    /// 現在地(先頭ページ)の取得成功時に呼ばれる。
    @available(*, deprecated, message: "Use recordToday(from:placeName:latitude:) to localize the orb's season.")
    @discardableResult
    func recordToday(from bundle: WeatherBundle, placeName: String) -> OrbRecordOutcome {
        recordToday(from: bundle, placeName: placeName, hemisphere: .northern, now: .now)
    }

    /// 緯度から半球だけを導き、正確な座標は空玉に保存しない。
    @discardableResult
    func recordToday(
        from bundle: WeatherBundle,
        placeName: String,
        latitude: Double,
        now: Date = .now
    ) -> OrbRecordOutcome {
        recordToday(
            from: bundle,
            placeName: placeName,
            hemisphere: Hemisphere.at(latitude: latitude),
            now: now
        )
    }

    private func recordToday(
        from bundle: WeatherBundle,
        placeName: String,
        hemisphere: Hemisphere,
        now: Date
    ) -> OrbRecordOutcome {
        // 保存キーは従来どおり端末の日付。日別予報の選択だけは地点の日付。
        let key = DailyOrb.key(for: now)
        let existing = orbs[key]
        let isFirstToday = existing == nil
        guard let today = bundle.dayForecast(for: now),
              Self.canRecordTemperature(today.tempMax),
              Self.canRecordTemperature(today.tempMin),
              today.tempMin <= today.tempMax else {
            // 現在気温や別の日の予報を代用せず、メモリ・revision・全保存先を保持する。
            return .waitingForDailyForecast(hasExistingOrb: !isFirstToday)
        }
        let kind = today.kind
        // These are the place attributes stored with an orb, including in old backups.
        // A refresh keeps the light of its first recording; a new place gets its own sky.
        let samePlaceOrb = existing.flatMap {
            $0.placeName == placeName && $0.hemisphere == hemisphere ? $0 : nil
        }
        let recordedTime = samePlaceOrb?.timeOfDay ?? TimeOfDay.at(
            now, sunrise: bundle.displaySunrise, sunset: bundle.displaySunset, isDay: bundle.isDay
        )

        // Find the preceding collected date during the existing collection check; even a
        // years-long gap needs no sorting or day-by-day calendar lookup.
        var collectedKinds: Set<WeatherKind> = []
        var previous: DailyOrb?
        for recorded in orbs.values {
            collectedKinds.insert(recorded.kind)
            if isFirstToday && recorded.dateKey < key && recorded.dateKey > (previous?.dateKey ?? "") {
                previous = recorded
            }
        }
        let alreadyHasKind = collectedKinds.contains(kind)
        let completesZukan = !alreadyHasKind && collectedKinds.count == WeatherKind.allCases.count - 1
        let streakIncludingToday = consecutiveDays(before: now) + 1
        // 節気の日と満月の夜も「特別な一日」としてクリスタルにする
        let isSpecialDay = SolarTerm.on(now) != nil
            || (!bundle.isDay && MoonPhase.on(now) == .fullMoon)
        let isMilestone = samePlaceOrb?.isMilestone == true || kind == .thunderstorm
            || Self.milestoneStreaks.contains(streakIncludingToday)
            || completesZukan
            || isSpecialDay

        var orb = DailyOrb(
            dateKey: key,
            kind: kind,
            tempMax: today.tempMax,
            tempMin: today.tempMin,
            humidity: bundle.humidity,
            precipProbability: today.precipitationProbability,
            placeName: placeName,
            isMilestone: isMilestone,
            timeOfDay: recordedTime,
            hemisphere: hemisphere
        )
        guard OrbBackupCodec.isValidOrb(orb) else {
            return .waitingForDailyForecast(hasExistingOrb: !isFirstToday)
        }
        if let existing {
            orb.usesAlternateLandscape = existing.usesAlternateLandscape
        } else if let previous, previous.landscapeName == orb.landscapeName {
            orb.usesAlternateLandscape = true
        }
        orbs[key] = orb
        revision &+= 1
        persist()
        return .recorded(OrbRecordResult(
            isFirstToday: isFirstToday,
            streak: streakIncludingToday,
            isMilestone: isMilestone,
            isNewKind: !alreadyHasKind,
            solarTerm: orb.solarTerm,
            isFullMoon: orb.moonPhase == MoonPhase.fullMoon
        ))
    }

    /// 独自の物理温度範囲は設けず、既存の摂氏/華氏表示で安全に整数化できるかを確認。
    /// NaN・無限大・極端な有限値はJSONやInt変換へ渡さない。
    private static func canRecordTemperature(_ value: Double) -> Bool {
        value.isFinite && UnitSystem.allCases.allSatisfy {
            Int(exactly: $0.convert(value).rounded()) != nil
        }
    }

    func orb(for date: Date) -> DailyOrb? {
        orbs[DailyOrb.key(for: date)]
    }

    /// 今日から遡って何日連続で玉があるか。
    var streak: Int { streak(at: Date()) }

    /// Use one captured date for coherent widget/card values at midnight.
    func streak(at date: Date) -> Int {
        orbs[DailyOrb.key(for: date)] != nil ? consecutiveDays(before: date) + 1 : 0
    }

    /// 指定日の"前日"から遡って、何日連続で玉があるか(指定日自体は数えない)。
    private func consecutiveDays(before date: Date) -> Int {
        var count = 0
        let calendar = Calendar.current
        guard var cursor = calendar.date(byAdding: .day, value: -1, to: date) else { return 0 }
        while orbs[DailyOrb.key(for: cursor)] != nil {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return count
    }

    /// 指定した月に含まれる玉の数。
    func count(inMonthOf date: Date) -> Int {
        orbs(inMonthOf: date).count
    }

    /// 指定した月の玉を日付順に返す。
    func orbs(inMonthOf date: Date) -> [DailyOrb] {
        let calendar = Calendar.current
        return orbs.values
            .filter {
                guard let orbDate = $0.date else { return false }
                return calendar.isDate(orbDate, equalTo: date, toGranularity: .month)
            }
            .sorted { $0.dateKey < $1.dateKey }
    }

    /// これまでに集めた「天気 × 時間帯」の組み合わせ。空玉ずかんのマスに対応する。
    var collectedSkies: Set<SkyVariant> {
        Set(orbs.values.map { SkyVariant(kind: $0.kind, timeOfDay: $0.timeOfDay) })
    }

    /// これまでに玉を記録した季節。
    var collectedSeasons: Set<Season> {
        Set(orbs.values.map(\.season))
    }

    /// その組み合わせを最初に記録した玉(ずかんの詳細表示用)。
    func firstOrb(of variant: SkyVariant) -> DailyOrb? {
        orbs.values
            .filter { $0.kind == variant.kind && $0.timeOfDay == variant.timeOfDay }
            .min { $0.dateKey < $1.dateKey }
    }

    /// その組み合わせを何個持っているか。
    func count(of variant: SkyVariant) -> Int {
        orbs.values.filter { $0.kind == variant.kind && $0.timeOfDay == variant.timeOfDay }.count
    }

    /// 空玉コレクションを利用者が保管できるJSONへ変換する。
    func exportBackupData() throws -> Data {
        try OrbBackupCodec.encode(orbs: orbs)
    }

    /// ファイルをまだ反映せず、追加・更新される件数だけを検証して返す。
    /// UIはこの結果を利用者へ示し、確認後に `importBackupData` を呼ぶ。
    func previewBackupImport(_ data: Data) throws -> OrbBackupImportResult {
        let archive = try OrbBackupCodec.decode(data)
        return try OrbBackupCodec.merging(existing: orbs, importing: archive.orbs).result
    }

    /// バックアップを既存コレクションへ安全にマージする。
    /// 同じ日はバックアップ側を採用するが、バックアップに無い日は削除しない。
    @discardableResult
    func importBackupData(
        _ data: Data,
        expectedRevision: UInt64? = nil
    ) throws -> OrbBackupImportResult {
        if let expectedRevision, expectedRevision != revision {
            throw OrbBackupError.collectionChanged
        }
        let archive = try OrbBackupCodec.decode(data)
        let outcome = try OrbBackupCodec.merging(existing: orbs, importing: archive.orbs)
        try persistImported(outcome.orbs)
        orbs = outcome.orbs
        revision &+= 1
        return outcome.result
    }

    /// 指定した月の振り返り。玉が1つも無い月は nil。
    func summary(forMonthOf date: Date) -> MonthSummary? {
        let monthOrbs = orbs(inMonthOf: date)
        guard !monthOrbs.isEmpty else { return nil }

        var counts: [WeatherKind: Int] = [:]
        for orb in monthOrbs { counts[orb.kind, default: 0] += 1 }

        return MonthSummary(
            month: date,
            orbCount: monthOrbs.count,
            // 「晴れ」は晴れ時々くもりも含めた体感ベースで数える
            sunnyDays: monthOrbs.filter { $0.kind == .clear || $0.kind == .partlyCloudy }.count,
            rainyDays: monthOrbs.filter { $0.kind == .rain || $0.kind == .drizzle || $0.kind == .thunderstorm }.count,
            hottest: monthOrbs.max { $0.tempMax < $1.tempMax },
            coldest: monthOrbs.min { $0.tempMin < $1.tempMin },
            milestoneCount: monthOrbs.filter(\.isMilestone).count,
            kindCounts: counts,
            firstSnowDate: monthOrbs.first { $0.kind == .snow }?.date
        )
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(orbs) {
            for store in stores {
                store.set(data, forKey: Self.storageKey)
            }
        }
    }

    /// 外部ファイル由来の復元では、全ストアへの書込みとread-backを確認してから
    /// メモリ上のコレクションを切り替える。途中失敗時は書込み済みストアを戻す。
    private func persistImported(_ importedOrbs: [String: DailyOrb]) throws {
        let data = try JSONEncoder().encode(importedOrbs)
        let previous = stores.map { $0.data(forKey: Self.storageKey) }

        for (index, store) in stores.enumerated() {
            store.set(data, forKey: Self.storageKey)
            guard store.data(forKey: Self.storageKey) == data else {
                for rollbackIndex in 0...index {
                    let rollbackStore = stores[rollbackIndex]
                    if let oldData = previous[rollbackIndex] {
                        rollbackStore.set(oldData, forKey: Self.storageKey)
                    } else {
                        rollbackStore.removeObject(forKey: Self.storageKey)
                    }
                }
                throw OrbBackupError.persistenceFailed
            }
        }
    }

}

/// ひと月ぶんの空の振り返り。共有カードの中身になる。
struct MonthSummary {
    let month: Date
    let orbCount: Int
    let sunnyDays: Int
    let rainyDays: Int
    let hottest: DailyOrb?
    let coldest: DailyOrb?
    let milestoneCount: Int
    let kindCounts: [WeatherKind: Int]

    // 記録のある日だけを振り返る。実際の初雪の日とは区別する。
    var firstSnowDate: Date? = nil

    enum Highlight: Equatable {
        case firstSnow(Date), firstOrb, sunny, rainy, milestone, varied
    }

    var highlight: Highlight {
        if let firstSnowDate { return .firstSnow(firstSnowDate) }
        guard orbCount > 1 else { return .firstOrb }
        let sunnyRatio = Double(sunnyDays) / Double(orbCount)
        let rainyRatio = Double(rainyDays) / Double(orbCount)
        if sunnyRatio >= 0.6 { return .sunny }
        if rainyRatio >= 0.5 { return .rainy }
        if milestoneCount > 0 { return .milestone }
        return .varied
    }
}
