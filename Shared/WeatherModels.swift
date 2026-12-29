import Foundation

// MARK: - Open-Meteo API レスポンス(timeformat=unixtime で取得)

struct ForecastResponse: Decodable {
    let latitude: Double
    let longitude: Double
    let timezone: String
    let utcOffsetSeconds: Int?
    let current: Current
    let hourly: Hourly
    let daily: Daily

    enum CodingKeys: String, CodingKey {
        case latitude, longitude, timezone, current, hourly, daily
        case utcOffsetSeconds = "utc_offset_seconds"
    }

    struct Current: Decodable {
        let time: Double
        let temperature: Double
        let humidity: Double
        let apparentTemperature: Double
        let isDay: Int
        let precipitation: Double
        let weatherCode: Int
        let windSpeed: Double
        let windDirection: Double
        let pressure: Double
        let uvIndex: Double?

        enum CodingKeys: String, CodingKey {
            case time
            case temperature = "temperature_2m"
            case humidity = "relative_humidity_2m"
            case apparentTemperature = "apparent_temperature"
            case isDay = "is_day"
            case precipitation
            case weatherCode = "weather_code"
            case windSpeed = "wind_speed_10m"
            case windDirection = "wind_direction_10m"
            case pressure = "pressure_msl"
            case uvIndex = "uv_index"
        }
    }

    struct Hourly: Decodable {
        let time: [Double]
        let temperature: [Double?]
        let weatherCode: [Int?]
        let precipitationProbability: [Double?]?
        let uvIndex: [Double?]?
        let visibility: [Double?]?
        var precipitation: [Double?]?

        enum CodingKeys: String, CodingKey {
            case time
            case temperature = "temperature_2m"
            case weatherCode = "weather_code"
            case precipitationProbability = "precipitation_probability"
            case uvIndex = "uv_index"
            case visibility, precipitation
        }
    }

    struct Daily: Decodable {
        let time: [Double]
        let weatherCode: [Int?]
        let temperatureMax: [Double?]
        let temperatureMin: [Double?]
        let sunrise: [Double?]
        let sunset: [Double?]
        let precipitationProbabilityMax: [Double?]?

        enum CodingKeys: String, CodingKey {
            case time
            case weatherCode = "weather_code"
            case temperatureMax = "temperature_2m_max"
            case temperatureMin = "temperature_2m_min"
            case sunrise
            case sunset
            case precipitationProbabilityMax = "precipitation_probability_max"
        }
    }
}

struct GeocodingResponse: Decodable {
    let results: [GeoPlace]?
}

struct GeoPlace: Decodable, Identifiable {
    let id: Int
    let name: String
    let latitude: Double
    let longitude: Double
    let country: String?
    let admin1: String?
}

// MARK: - アプリ内ドメインモデル

/// 降水確率の有効範囲。保存値を変更せず、表示や判断の直前に検証する。
enum PrecipitationProbability {
    static func valid(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (0...100).contains(value) else { return nil }
        return value
    }

    static func displayedInteger(_ value: Double?) -> Int? {
        valid(value).map { Int($0.rounded()) }
    }

    /// 指定時刻からの1時間は、その1時間後のタイムスタンプの確率に対応する。
    static func starting(at date: Date, in hours: [HourForecast]) -> Double? {
        let end = date.addingTimeInterval(3600)
        // Duplicate timestamps are ambiguous, including when one is missing.
        // Do not silently choose the first value as the hourly forecast.
        let matches = hours.filter { $0.date == end }
        guard matches.count == 1 else { return nil }
        return valid(matches[0].precipitationProbability)
    }

    /// 各値はタイムスタンプ直前の1時間。対象期間と重なる予報を時刻順に返す。
    static func overlapping(hours: [HourForecast], from start: Date, until end: Date) -> [HourForecast] {
        guard end > start else { return [] }
        return hours.filter { $0.date > start && $0.date.addingTimeInterval(-3600) < end }
            .sorted { $0.date < $1.date }
    }

    static func completeMaximum(hours: [HourForecast], from start: Date, until end: Date) -> Double? {
        peak(hours: hours, from: start, until: end)?.probability
    }

    struct Peak {
        let probability: Double
        let firstInterval: DateInterval
        let occursAgain: Bool
    }

    static func peak(hours: [HourForecast], from start: Date, until end: Date) -> Peak? {
        let window = overlapping(hours: hours, from: start, until: end)
        guard let first = window.first, let last = window.last,
              first.date.addingTimeInterval(-3600) <= start, last.date >= end,
              zip(window, window.dropFirst()).allSatisfy({ $0.1.date.timeIntervalSince($0.0.date) == 3600 })
        else { return nil }
        let values = window.compactMap { valid($0.precipitationProbability) }
        guard values.count == window.count, let maximum = values.max(),
              let firstIndex = values.firstIndex(of: maximum) else { return nil }
        let afterPeak = values[firstIndex...].firstIndex { $0 != maximum } ?? values.endIndex
        let interval = DateInterval(start: max(start, window[firstIndex].date.addingTimeInterval(-3600)),
                                    end: min(end, window[afterPeak - 1].date))
        return Peak(probability: maximum, firstInterval: interval, occursAgain: values[afterPeak...].contains(maximum))
    }
}

struct HourForecast: Identifiable, Codable {
    let id: Int
    let date: Date
    let temperature: Double
    let kind: WeatherKind
    let isDay: Bool
    let precipitationProbability: Double?
    /// Total precipitation in mm over the hour ending at date. Older snapshots have no value.
    let precipitationMM: Double?
    /// nil in older caches: their day/night value cannot be verified.
    let daylightKnown: Bool?

    init(id: Int, date: Date, temperature: Double, kind: WeatherKind, isDay: Bool,
         precipitationProbability: Double?, daylightKnown: Bool? = true, precipitationMM: Double? = nil) {
        self.id = id
        self.date = date
        self.temperature = temperature
        self.kind = kind
        self.isDay = isDay
        self.precipitationProbability = precipitationProbability
        self.daylightKnown = daylightKnown
        self.precipitationMM = Self.validAmount(precipitationMM)
    }

    static func validAmount(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0, Int(exactly: value.rounded()) != nil else { return nil }
        return value
    }

    /// Display columns are labelled by the start, not the end, of the interval.
    static func amountsByStart(_ hours: [HourForecast]) -> [Date: Double] {
        var amounts: [Date: Double] = [:]
        for hour in orderedUnique(hours) {
            amounts[hour.date.addingTimeInterval(-3600)] = validAmount(hour.precipitationMM)
        }
        return amounts
    }

    var hasKnownDaylight: Bool { daylightKnown == true }

    /// 保存済みデータも表示時に順序を揃え、同時刻の曖昧な予報は選ばない。
    static func orderedUnique(_ hours: [HourForecast]) -> [HourForecast] {
        let counts = Dictionary(hours.map { ($0.date, 1) }, uniquingKeysWith: +)
        return hours.filter { counts[$0.date] == 1 }.sorted { $0.date < $1.date }
    }
}

/// 降水確率と量は end の直前1時間、天気の種類はその開始時刻の予報。
struct PrecipitationHour: Codable, Equatable, Sendable {
    let end: Date
    let probability: Double?
    let millimeters: Double?
    var kind: WeatherKind? = nil
}

struct DayForecast: Identifiable, Codable {
    let id: Int
    let date: Date
    let kind: WeatherKind
    let tempMax: Double
    let tempMin: Double
    let precipitationProbability: Double?
    /// 地点の暦日ごとに保持する。旧キャッシュと降水情報がない日は nil。
    var precipitationHours: [PrecipitationHour]? = nil

    /// 不正な最高・最低を正常な予報として表示しない。保存値は変更しない。
    var hasValidTemperatureRange: Bool {
        func displayable(_ value: Double) -> Bool {
            value.isFinite && Int(exactly: value.rounded()) != nil
                && Int(exactly: UnitSystem.fahrenheit.convert(value).rounded()) != nil
        }
        return displayable(tempMax) && displayable(tempMin) && tempMin <= tempMax
    }
}

/// オフラインキャッシュのため Codable。タイムゾーンは識別子文字列で保持する。
struct WeatherBundle: Codable {
    let fetchedAt: Date
    let timeZoneID: String

    var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? .current }

    let temperature: Double
    let apparentTemperature: Double
    let kind: WeatherKind
    let isDay: Bool
    let humidity: Double
    let windSpeed: Double
    let windDirection: Double
    let pressure: Double
    /// nil は欠測。0(弱い)という正常値と区別するため、取れなかったときに 0 を入れない。
    /// Codable は省略可能として扱うので、1.8.5 以前が保存した数値入りのキャッシュもそのまま読める。
    let uvIndex: Double?
    let visibility: Double?

    let sunrise: Date
    let sunset: Date

    /// 同じ時刻は、白夜・極夜など日の出入りがない日の応答にも使われる。
    /// 保存済みの日時は変えず、表示や演出では時刻として扱わない。
    var hasDistinctSunEvents: Bool { sunrise != sunset }
    var displaySunrise: Date? { hasDistinctSunEvents ? sunrise : nil }
    var displaySunset: Date? { hasDistinctSunEvents ? sunset : nil }

    let hours: [HourForecast]
    let days: [DayForecast]

    /// 画面用の時間列より後にある、次の朝の傘通知用の予報。保存・共有はしない。
    var additionalMorningHours: [HourForecast] = []

    // 現在の予報のうち、描画で雨脚を変えられる場合のみ。保存・共有形式は維持する。
    enum RainIntensity {
        case light, heavy
        init?(code: Int) {
            switch code {
            case 61, 80: self = .light
            case 65, 82: self = .heavy
            default: return nil
            }
        }
    }
    var rainIntensity: RainIntensity?

    // 判断が分かれた現在値だけに印を付ける。従来の kind は旧版でも読める値に保ち、
    // 日別の空玉コレクションや時間別予報に「雨か雪」の種類を増やさない。
    var rainOrSnow: Bool?
    var isRainOrSnow: Bool { rainOrSnow == true && (kind == .rain || kind == .drizzle) }
    var currentLabel: String { isRainOrSnow ? String(localized: "雨か雪") : kind.label }
    var currentSymbolName: String { isRainOrSnow ? "cloud.sleet.fill" : kind.symbolName(isDay: isDay) }

    private enum CodingKeys: String, CodingKey {
        case fetchedAt, timeZoneID, temperature, apparentTemperature, kind, isDay, humidity
        case windSpeed, windDirection, pressure, uvIndex, visibility, sunrise, sunset, hours, days, rainOrSnow
    }

    /// キャッシュが日をまたいでも「昨日」を今日として扱わない。
    func dayForecast(for date: Date = .now) -> DayForecast? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let matching = days.filter { calendar.isDate($0.date, inSameDayAs: date) }
        guard matching.count == 1, matching[0].hasValidTemperatureRange else { return nil }
        return matching[0]
    }

    /// 現在時刻から表示可能な時間別予報。時刻境界のずれを30分だけ許容する。
    func upcomingHours(from date: Date = .now) -> [HourForecast] {
        let cutoff = date.addingTimeInterval(-30 * 60)
        return hours.filter { $0.date >= cutoff }
    }

    /// 現在の時間帯を除き、次の時間帯から表示する予報。
    func futureHourForecasts(from date: Date = .now, limit: Int = 6) -> [HourForecast] {
        guard limit > 0 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let nextHour = calendar.dateInterval(of: .hour, for: date)?.end else { return [] }
        return Array(HourForecast.orderedUnique(hours).lazy.filter { $0.date >= nextHour }.prefix(limit))
    }

    /// ウィジェットは次の時間帯から、ひとつおきに最大4件を表示する。
    func widgetHourForecasts(from date: Date) -> [HourForecast] {
        futureHourForecasts(from: date, limit: 8).enumerated()
            .filter { $0.offset.isMultiple(of: 2) }
            .map(\.element)
    }

    /// 現地タイムゾーンの今日以降だけを返し、日跨ぎキャッシュの昨日を除く。
    func upcomingDays(from date: Date = .now) -> [DayForecast] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let startOfToday = calendar.startOfDay(for: date)
        return days.filter { day in
            day.hasValidTemperatureRange && day.date >= startOfToday
                && days.lazy.filter { calendar.isDate($0.date, inSameDayAs: day.date) }.prefix(2).count == 1
        }.sorted { $0.date < $1.date }
    }

    var todayMax: Double? { dayForecast()?.tempMax }


    /// 直近 N 時間以内の最大降水確率。傘指数・洗濯指数のように「今から数時間」を
    /// 判断材料にしたい場面で使う。`days.first` の「今日1日の最大値」だと、
    /// 深夜の雨予報のせいで日中ずっと高い数値のままになるなど実感とズレるため。
    func maxPrecipitationProbability(withinHours limit: Int, now: Date = .now) -> Double? {
        guard limit > 0 else { return nil }
        let end = now.addingTimeInterval(Double(limit) * 3600)
        // A duplicated timestamp is ambiguous, including a valid/missing pair.
        let uniqueHours = HourForecast.orderedUnique(hours)
        let relevant = PrecipitationProbability.overlapping(hours: uniqueHours, from: now, until: end)
            .compactMap { PrecipitationProbability.valid($0.precipitationProbability) }
        return relevant.max()
    }

    /// 判断対象の時間別予報が連続し、すべて有効な確率を持つか。
    func hasCompletePrecipitationForecast(withinHours limit: Int, now: Date = .now) -> Bool {
        guard limit > 0 else { return false }
        return PrecipitationProbability.completeMaximum(hours: hours, from: now, until: now.addingTimeInterval(Double(limit) * 3600)) != nil
    }
    var todayMin: Double? { dayForecast()?.tempMin }
}

// MARK: - 保存地点・設定

struct SavedPlace: Codable, Identifiable, Equatable, Hashable {
    /// 現在地は測位のたびに座標の下位桁が揺れるため、座標を ID にすると
    /// 起動ごとに別ページ扱いになりキャッシュが永遠にヒットしない。
    /// 現在地は固定 ID にして「圏外でも前回の現在地データを表示できる」ようにする。
    var id: String { isCurrentLocation ? "current-location" : "\(latitude),\(longitude)" }
    let name: String
    let detail: String
    let latitude: Double
    let longitude: Double
    var isCurrentLocation: Bool = false

    /// 位置情報を許可してもらえなかったときに最初に見せる地点。
    /// 名前は表示にしか使わない(ID は座標から作る)ので、言語に合わせて訳してよい。
    static let fallback = SavedPlace(
        name: String(localized: "東京"),
        detail: String(localized: "日本"),
        latitude: 35.6895,
        longitude: 139.6917
    )
}

/// 表示に使う単位系。気温だけでなく風速・気圧・距離もまとめて切り替える。
/// 華氏を選ぶのは主にヤード・ポンド圏のユーザーなので、
/// 気温だけ華氏で風速が m/s のままだと表示がちぐはぐになる。
enum UnitSystem: String, Codable, CaseIterable, Identifiable {
    case celsius
    case fahrenheit

    var id: String { rawValue }
    var label: String {
        self == .celsius
            ? String(localized: "メートル法 (°C・m/s)")
            : String(localized: "ヤード・ポンド法 (°F・mph)")
    }
    var suffix: String { self == .celsius ? "°C" : "°F" }

    /// 初回だけ端末地域に合う単位を選ぶ。英国は気温に摂氏を使うため
    /// `.uk` をメートル法側にし、明示的に米国式の地域だけ華氏にする。
    static func defaultSystem(for measurementSystem: Locale.MeasurementSystem) -> UnitSystem {
        measurementSystem == .us ? .fahrenheit : .celsius
    }

    static var localeDefault: UnitSystem {
        defaultSystem(for: Locale.current.measurementSystem)
    }

    func convert(_ celsius: Double) -> Double {
        self == .celsius ? celsius : celsius * 9 / 5 + 32
    }

    /// 保存済みデータを含め、整数で表せない値は表示不能として扱う。
    func roundedTemperature(_ celsius: Double?) -> Int? {
        guard let celsius else { return nil }
        let value = convert(celsius)
        guard value.isFinite else { return nil }
        return Int(exactly: value.rounded())
    }

    func degrees(_ celsius: Double?) -> String {
        guard let value = roundedTemperature(celsius) else { return "--°" }
        return "\(value)°"
    }

    // MARK: 風速

    /// m/s を表示用の値に変換する(華氏側は mph)
    func windSpeed(_ metersPerSecond: Double) -> Double {
        self == .celsius ? metersPerSecond : metersPerSecond * 2.236936
    }
    var windSpeedUnit: String { self == .celsius ? "m/s" : "mph" }

    // MARK: 気圧

    /// hPa を表示用の値に変換する(華氏側は inHg)
    func pressure(_ hectopascals: Double) -> Double {
        self == .celsius ? hectopascals : hectopascals * 0.02952998
    }
    var pressureUnit: String { self == .celsius ? "hPa" : "inHg" }
    /// inHg は小数第2位まで見せないと変化が分からない
    var pressureFractionDigits: Int { self == .celsius ? 0 : 2 }

    // MARK: 距離(視程)

    /// メートルを表示用の値に変換する(華氏側はマイル)
    func distance(_ meters: Double) -> Double {
        self == .celsius ? meters / 1000 : meters / 1609.344
    }
    var distanceUnit: String { self == .celsius ? "km" : "mi" }
}
