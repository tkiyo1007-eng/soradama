import Foundation

enum WeatherServiceError: LocalizedError {
    case badURL
    case badResponse
    case currentTimeMismatch
    case outdatedCurrentWeather

    var errorDescription: String? {
        switch self {
        case .badURL:      return String(localized: "リクエストの生成に失敗しました。")
        case .badResponse: return String(localized: "天気データの取得に失敗しました。しばらくしてからお試しください。")
        case .currentTimeMismatch: return String(localized: "天気の時刻が合いません。端末の日時を確認して、しばらくしてからもう一度お試しください。")
        case .outdatedCurrentWeather: return String(localized: "取得した天気が古いため更新できません。端末の日時を確認し、しばらくしてからもう一度お試しください。")
        }
    }
}

extension Error {
    /// ユーザーに見せる用の日本語メッセージ。
    /// `localizedDescription` をそのまま出すと、圏外やタイムアウト時に
    /// 「The operation couldn't be completed. (NSURLErrorDomain error -1009.)」
    /// のような英語のシステムメッセージが表示されてしまうため、
    /// よくある通信エラーは自前の文言に置き換える。
    var soradamaMessage: String {
        if let localized = self as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        guard let urlError = self as? URLError else {
            return String(localized: "天気データの取得に失敗しました。しばらくしてからお試しください。")
        }
        switch urlError.code {
        case .notConnectedToInternet:
            return String(localized: "インターネットに接続されていません。通信環境をご確認ください。")
        case .timedOut:
            return String(localized: "通信がタイムアウトしました。電波の良い場所でお試しください。")
        case .networkConnectionLost:
            return String(localized: "通信が途中で切れました。もう一度お試しください。")
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return String(localized: "天気情報サーバーに接続できませんでした。しばらくしてからお試しください。")
        case .dataNotAllowed:
            return String(localized: "モバイルデータ通信を利用できません。通信設定をご確認ください。")
        default:
            return String(localized: "天気データの取得に失敗しました。通信環境をご確認ください。")
        }
    }
}

struct WeatherService {
    // Current conditions use 15-minute model steps. Allow an extra step for
    // clock skew, but never let a far-future response suppress refreshes.
    static let maximumFutureOffset: TimeInterval = 30 * 60

    static func hasAcceptableCurrentTime(_ date: Date, relativeTo now: Date) -> Bool {
        let offset = date.timeIntervalSince(now)
        return offset.isFinite && offset <= maximumFutureOffset
    }

    static func validatedCurrentTime(_ bundle: WeatherBundle, now: Date = .now) throws -> WeatherBundle {
        let age = now.timeIntervalSince(bundle.fetchedAt)
        guard hasAcceptableCurrentTime(bundle.fetchedAt, relativeTo: now) else {
            throw WeatherServiceError.currentTimeMismatch
        }
        guard age <= WeatherSnapshotCache.maximumAge else { throw WeatherServiceError.outdatedCurrentWeather }
        return bundle
    }
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
            return
        }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        self.session = URLSession(configuration: config)
    }

    /// 気象庁(JMA)モデルのカバー範囲(日本近域)。この範囲内では
    /// グローバルモデルより精度の高い JMA MSM/GSM を主モデルに使う。
    /// 緯度だけで判定すると、同じ緯度帯の海外(アテネなど)まで拾ってしまうので
    /// 経度も必ず見る。テストから呼べるようにしてある。
    static func usesJMAModel(latitude: Double, longitude: Double) -> Bool {
        (20.0...47.5).contains(latitude) && (122.0...154.0).contains(longitude)
    }

    func fetch(latitude: Double, longitude: Double, includeYesterday: Bool = false) async throws -> WeatherBundle {
        let useJMA = Self.usesJMAModel(latitude: latitude, longitude: longitude)

        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        var queryItems: [URLQueryItem] = [
            .init(name: "latitude", value: String(latitude)),
            .init(name: "longitude", value: String(longitude)),
            .init(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,weather_code,wind_speed_10m,wind_direction_10m,pressure_msl,uv_index"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,uv_index,visibility,precipitation"),
            .init(name: "precipitation_unit", value: "mm"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,precipitation_probability_max"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime"),
            .init(name: "forecast_days", value: "10"),
            .init(name: "wind_speed_unit", value: "ms"),
        ]
        // ホームの最高気温比較だけで使用。降水確率などの補完リクエストは従来どおり。
        if includeYesterday {
            queryItems.append(.init(name: "past_days", value: "1"))
        }
        if useJMA {
            queryItems.append(.init(name: "models", value: "jma_seamless"))
        }
        components?.queryItems = queryItems
        guard let url = components?.url else { throw WeatherServiceError.badURL }

        if useJMA {
            // JMA モデルは UV 指数・視程・降水確率を提供しないため、
            // その3項目だけグローバルモデルから並行取得して補完する。
            // 補完側の失敗は致命的ではないので、失敗時は主データのみで続行する。
            async let primaryTask: ForecastResponse = request(url)
            async let supplementTask: SupplementResponse? = fetchSupplement(latitude: latitude, longitude: longitude)
            let primary = try await primaryTask
            let supplement = await supplementTask
            return try Self.validatedCurrentTime(Self.bundle(from: Self.merge(primary: primary, supplement: supplement)))
        }

        let decoded: ForecastResponse = try await request(url)
        return try Self.validatedCurrentTime(Self.bundle(from: decoded))
    }

    private func request<T: Decodable>(_ url: URL) async throws -> T {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw WeatherServiceError.badResponse
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - JMA モデルの欠損項目(UV・視程・降水確率)の補完

    struct SupplementResponse: Decodable {
        let hourly: Hourly
        let daily: Daily

        struct Hourly: Decodable {
            let time: [Double]
            let precipitationProbability: [Double?]?
            let uvIndex: [Double?]?
            let visibility: [Double?]?

            enum CodingKeys: String, CodingKey {
                case time
                case precipitationProbability = "precipitation_probability"
                case uvIndex = "uv_index"
                case visibility
            }
        }
        struct Daily: Decodable {
            let time: [Double]
            let precipitationProbabilityMax: [Double?]?

            enum CodingKeys: String, CodingKey {
                case time
                case precipitationProbabilityMax = "precipitation_probability_max"
            }
        }
    }

    private func fetchSupplement(latitude: Double, longitude: Double) async -> SupplementResponse? {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            .init(name: "latitude", value: String(latitude)),
            .init(name: "longitude", value: String(longitude)),
            .init(name: "hourly", value: "precipitation_probability,uv_index,visibility"),
            .init(name: "daily", value: "precipitation_probability_max"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime"),
            .init(name: "forecast_days", value: "10"),
        ]
        guard let url = components?.url else { return nil }
        return try? await request(url)
    }

    /// 主データ(JMA)の時刻グリッドに合わせて、補完データの UV・視程・降水確率を割り当てる。
    /// JMA モデルが返さない項目(降水確率・UV・視程)を、グローバルモデルの
    /// 並行リクエストで補う。時刻の粒度が食い違うことがあるため、
    /// 時刻をキーにして引き当てる(添字で合わせると1時間ずれる)。
    ///
    /// ここが壊れると傘指数と洗濯指数が丸ごと消えるので、テストから呼べるようにしてある。
    static func merge(primary: ForecastResponse, supplement: SupplementResponse?) -> ForecastResponse {
        guard let supplement else { return primary }

        func aligned(_ values: [Double?]?, times: [Double], to targetTimes: [Double]) -> [Double?]? {
            guard let values else { return nil }
            var lookup: [Double: Double?] = [:]
            var seen = Set<Double>()
            var duplicates = Set<Double>()
            for (index, time) in times.enumerated() {
                guard seen.insert(time).inserted else {
                    duplicates.insert(time)
                    continue
                }
                if index < values.count { lookup[time] = values[index] }
            }
            // 同じ時刻に複数の値があるときは、順序で正解を選べない。
            // 欠測や短い配列との重複も曖昧として扱う。
            return targetTimes.map { duplicates.contains($0) ? nil : (lookup[$0] ?? nil) }
        }

        let hourly = ForecastResponse.Hourly(
            time: primary.hourly.time,
            temperature: primary.hourly.temperature,
            weatherCode: primary.hourly.weatherCode,
            precipitationProbability: aligned(
                supplement.hourly.precipitationProbability,
                times: supplement.hourly.time,
                to: primary.hourly.time
            ),
            uvIndex: aligned(supplement.hourly.uvIndex, times: supplement.hourly.time, to: primary.hourly.time),
            visibility: aligned(supplement.hourly.visibility, times: supplement.hourly.time, to: primary.hourly.time),
            precipitation: primary.hourly.precipitation
        )
        let daily = ForecastResponse.Daily(
            time: primary.daily.time,
            weatherCode: primary.daily.weatherCode,
            temperatureMax: primary.daily.temperatureMax,
            temperatureMin: primary.daily.temperatureMin,
            sunrise: primary.daily.sunrise,
            sunset: primary.daily.sunset,
            precipitationProbabilityMax: aligned(
                supplement.daily.precipitationProbabilityMax,
                times: supplement.daily.time,
                to: primary.daily.time
            )
        )
        return ForecastResponse(
            latitude: primary.latitude,
            longitude: primary.longitude,
            timezone: primary.timezone,
            utcOffsetSeconds: primary.utcOffsetSeconds,
            current: primary.current,
            hourly: hourly,
            daily: daily
        )
    }

    /// 画面と空玉が整数として表示できる値だけを受け取る。
    private static func isDisplayableInteger(_ value: Double) -> Bool {
        value.isFinite && Int(exactly: value.rounded()) != nil
    }

    private static func isDisplayableTemperature(_ value: Double) -> Bool {
        isDisplayableInteger(value) && isDisplayableInteger(UnitSystem.fahrenheit.convert(value))
    }

    enum CurrentPrecipitation {
        case unchanged, snow, rainOrSnow
    }

    /// 現在値のみに使用。Open-Meteo の JMA 降雪量も気温・降水量からの推定で、
    /// 天気コードとは独立の観測ではない。追加の通信をせず同時刻の湿度で補う。
    static func currentPrecipitation(code: Int, temperature t: Double, humidity: Double,
                                     precipitation: Double, timeZoneID: String) -> CurrentPrecipitation {
        // 日本の霧雨と弱い雨だけ。着氷性の雨・霧雨、強い雨、雷などを上書きしない。
        guard timeZoneID == "Asia/Tokyo", [51, 53, 55, 61].contains(code),
              precipitation.isFinite, precipitation > 0, (0...3).contains(t),
              humidity > 60, humidity <= 100 else { return .unchanged }

        // 松尾ほか (1981) p.467。輪島・松本・日光の地上気温(℃)と相対湿度(%)の観測式。
        // https://doi.org/10.2151/jmsj1965.59.4_462
        // 3地点とも雪の側にあり、さらに湿度5ポイントの余裕を取れるときに限る。
        // この余裕と適用範囲は空玉の保守的な設定。温度・湿度は丸める前の値を使う。
        let snowLimit = min(93 - 7.5 * t, 96 - 7.3 * t, 91 - 6.2 * t)
        if humidity < snowLimit - 5 { return .snow }
        let rainLimit = min(46 * sqrt(6.2 - t), 39 * sqrt(7.2 - t), 43 * sqrt(6.8 - t))
        return humidity <= rainLimit ? .rainOrSnow : .unchanged
    }

    /// 一覧・通知用の時間数に絞る前に、日別の降水情報だけを取り出す。
    /// 開始時点の天気が不明でも、その後の1時間の量や確率は独立に使える。
    private static func precipitationHours(_ hourly: ForecastResponse.Hourly, orderedIndices: [Int],
                                           timeCounts: [Double: Int]) -> [PrecipitationHour] {
        var kinds: [Double: WeatherKind] = [:]
        var result: [PrecipitationHour] = []
        for index in orderedIndices {
            let time = hourly.time[index]
            guard time.isFinite, timeCounts[time] == 1 else { continue }
            if hourly.weatherCode.indices.contains(index), let code = hourly.weatherCode[index] {
                kinds[time] = WeatherKind(wmoCode: code)
            }
            let probability = hourly.precipitationProbability.flatMap { values in
                values.indices.contains(index) ? PrecipitationProbability.valid(values[index]) : nil
            }
            let amount = hourly.precipitation.flatMap { values in
                values.indices.contains(index) ? HourForecast.validAmount(values[index]) : nil
            }
            guard probability != nil || amount != nil else { continue }
            result.append(PrecipitationHour(end: Date(timeIntervalSince1970: time), probability: probability,
                                            millimeters: amount, kind: kinds[time - 3600]))
        }
        return result
    }

    static func bundle(from response: ForecastResponse) throws -> WeatherBundle {
        // 未知の現在天気や昼夜は推測せず、取得失敗として扱う。
        guard TimeZone(identifier: response.timezone) != nil,
              let currentKind = WeatherKind(wmoCode: response.current.weatherCode),
              (0...1).contains(response.current.isDay),
              isDisplayableTemperature(response.current.temperature),
              isDisplayableTemperature(response.current.apparentTemperature),
              isDisplayableInteger(response.current.humidity),
              isDisplayableInteger(response.current.windSpeed),
              isDisplayableInteger(UnitSystem.fahrenheit.windSpeed(response.current.windSpeed)),
              response.current.windDirection.isFinite,
              response.current.pressure.isFinite else {
            throw WeatherServiceError.badResponse
        }
        let now = Date(timeIntervalSince1970: response.current.time)
        let isDay = response.current.isDay == 1

        // 既存の未来側25件を保ちつつ、表示用に現在の時間の予報も残す。
        // 追加した現在の時間は既存の30分基準の傘指数・通知には含めない。
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: response.timezone) ?? .current
        let currentHour = calendar.dateInterval(of: .hour, for: now)
        let originalCutoff = now.addingTimeInterval(-1800)
        var originalCount = 0
        var hours: [HourForecast] = []
        var additionalMorningHours: [HourForecast] = []
        // 次の端末時刻7〜19時を日中の取得でもカバーする。予報の時刻差や
        // 夏時間の切替も見込み、受信済みのうち最大2日先までを使う。
        let morningLimit = now.addingTimeInterval(48 * 3600)
        let hourly = response.hourly
        let hourlyTimeCounts = Dictionary(hourly.time.map { ($0, 1) }, uniquingKeysWith: +)
        // 提供順が乱れていても、現在に近い予報から上限を適用する。
        let orderedIndices = hourly.time.indices.sorted { hourly.time[$0] < hourly.time[$1] }
        for index in orderedIndices {
            let date = Date(timeIntervalSince1970: hourly.time[index])
            let isOriginal = date >= originalCutoff
            let isCurrentHour = currentHour?.contains(date) == true
            let forDisplay = isOriginal ? originalCount < 25 : isCurrentHour
            guard forDisplay || (isOriginal && date <= morningLimit) else { continue }
            // 時刻順に処理するため、配列が短い行を飛ばしても後続に有効な添字があり得る。
            guard index < hourly.temperature.count, index < hourly.weatherCode.count else { continue }
            if isOriginal { originalCount += 1 }
            // 重複した時刻はどちらの予報が正しいか判断できない。
            // 片方が欠測でも、残りを確かな予報として採用しない。
            guard hourlyTimeCounts[hourly.time[index]] == 1 else { continue }
            // 欠測を晴れや0度に置き換えず、その時刻の予報だけを省く。
            guard let temperature = hourly.temperature[index], isDisplayableTemperature(temperature),
                  let weatherCode = hourly.weatherCode[index],
                  let kind = WeatherKind(wmoCode: weatherCode) else { continue }
            let probability = hourly.precipitationProbability?.indices.contains(index) == true
                ? hourly.precipitationProbability?[index] : nil
            let daylight = Self.daylight(at: date, response: response, calendar: calendar)
            let hour = HourForecast(
                id: index,
                date: date,
                temperature: temperature,
                kind: kind,
                isDay: daylight ?? false,
                precipitationProbability: probability ?? nil,
                daylightKnown: daylight != nil,
                precipitationMM: hourly.precipitation.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            )
            if forDisplay {
                hours.append(hour)
            } else {
                additionalMorningHours.append(hour)
            }
        }

        var days: [DayForecast] = []
        let daily = response.daily
        let precipitation = precipitationHours(hourly, orderedIndices: orderedIndices, timeCounts: hourlyTimeCounts)
        let dailyDates = daily.time.map {
            Self.dailyDate($0, timezone: response.timezone, utcOffsetSeconds: response.utcOffsetSeconds)
        }
        for index in daily.time.indices {
            // Reject duplicate local dates before filtering invalid values;
            // otherwise an invalid duplicate could make the other look unique.
            guard dailyDates.lazy.filter({ calendar.isDate($0, inSameDayAs: dailyDates[index]) }).prefix(2).count == 1 else { continue }
            guard index < daily.weatherCode.count,
                  index < daily.temperatureMax.count,
                  index < daily.temperatureMin.count else { break }
            // 日ごとの欠測も、日付や後続の予報をずらさずに省く。
            guard let weatherCode = daily.weatherCode[index],
                  let kind = WeatherKind(wmoCode: weatherCode),
                  let maximum = daily.temperatureMax[index], isDisplayableTemperature(maximum),
                  let minimum = daily.temperatureMin[index], isDisplayableTemperature(minimum) else { continue }
            let probability = daily.precipitationProbabilityMax?.indices.contains(index) == true
                ? daily.precipitationProbabilityMax?[index] : nil
            // 0時の値は前日の最後の1時間。夏時間の切替日も現地の翌日0時までを含める。
            let dayHours = calendar.dateInterval(of: .day, for: dailyDates[index]).map { day in
                precipitation.filter { $0.end > day.start && $0.end <= day.end }
            } ?? []
            days.append(DayForecast(
                id: index,
                date: dailyDates[index],
                kind: kind,
                tempMax: maximum,
                tempMin: minimum,
                precipitationProbability: probability ?? nil,
                precipitationHours: dayHours.isEmpty ? nil : dayHours
            ))
        }

        // UV / 視程は現在時刻から30分以内の毎時データで補完する。
        // 時刻に欠けがある場合、遠い値を現在の情報として表示しない。
        // 見つからなければ欠測(nil)のまま渡す。0 は正常な値。
        let nearestHourIndex = hourly.time.indices.min { lhs, rhs in
            abs(hourly.time[lhs] - response.current.time) < abs(hourly.time[rhs] - response.current.time)
        }
        var uv: Double? = response.current.uvIndex.flatMap { isDisplayableInteger($0) ? $0 : nil }
        var visibility: Double?
        if let index = nearestHourIndex,
           hourlyTimeCounts[hourly.time[index]] == 1,
           abs(hourly.time[index] - response.current.time) <= 1800 {
            if uv == nil, let values = hourly.uvIndex, values.indices.contains(index) {
                uv = values[index].flatMap { isDisplayableInteger($0) ? $0 : nil }
            }
            if let values = hourly.visibility, values.indices.contains(index) {
                visibility = values[index].flatMap { $0.isFinite ? $0 : nil }
            }
        }

        // 今日の値を日付で照合する。提供順が乱れた場合や今日が欠測の場合に、
        // 別の日の日の出・日の入りを今日のものとして表示しない。
        let todayIndices = dailyDates.indices.filter { calendar.isDate(dailyDates[$0], inSameDayAs: now) }
        // 旧形式のキャッシュは2つの日時を必須としている。片方でも欠ける場合は
        // 同じ日時を入れて一組の欠測とし、表示側が実際の時刻として扱わないようにする。
        let sunrise: Date
        let sunset: Date
        if todayIndices.count == 1, let index = todayIndices.first,
           daily.sunrise.indices.contains(index), daily.sunset.indices.contains(index),
           let rise = daily.sunrise[index], let set = daily.sunset[index] {
            sunrise = Date(timeIntervalSince1970: rise)
            sunset = Date(timeIntervalSince1970: set)
        } else {
            sunrise = now
            sunset = now
        }

        let current = response.current
        let phase: CurrentPrecipitation = usesJMAModel(latitude: response.latitude, longitude: response.longitude)
            ? currentPrecipitation(code: current.weatherCode, temperature: current.temperature,
                                   humidity: current.humidity, precipitation: current.precipitation,
                                   timeZoneID: response.timezone)
            : .unchanged
        return WeatherBundle(
            fetchedAt: now,
            timeZoneID: response.timezone,
            temperature: response.current.temperature,
            apparentTemperature: response.current.apparentTemperature,
            kind: phase == .snow ? .snow : currentKind,
            isDay: isDay,
            humidity: response.current.humidity,
            windSpeed: response.current.windSpeed,
            windDirection: response.current.windDirection,
            pressure: response.current.pressure,
            uvIndex: uv,
            visibility: visibility,
            sunrise: sunrise,
            sunset: sunset,
            hours: hours,
            days: days.sorted { $0.date < $1.date },
            additionalMorningHours: additionalMorningHours,
            rainIntensity: phase == .unchanged ? .init(code: current.weatherCode) : nil,
            rainOrSnow: phase == .rainOrSnow ? true : nil
        )
    }

    /// 日別UNIX値はレスポンスの固定オフセットで日付を示す。夏時間の境界で
    /// 地点の実オフセットが異なる場合も、提供元の日付を地点の暦で保持する。
    static func dailyDate(_ timestamp: Double, timezone: String, utcOffsetSeconds: Int?) -> Date {
        let original = Date(timeIntervalSince1970: timestamp)
        guard timestamp.isFinite, let offset = utcOffsetSeconds,
              let sourceZone = TimeZone(secondsFromGMT: offset),
              let localZone = TimeZone(identifier: timezone) else { return original }
        var sourceCalendar = Calendar(identifier: .gregorian)
        sourceCalendar.timeZone = sourceZone
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = localZone
        let parts = sourceCalendar.dateComponents([.year, .month, .day], from: original)
        let localParts = localCalendar.dateComponents([.year, .month, .day], from: original)
        guard parts != localParts else { return original }
        var noon = parts
        noon.hour = 12
        guard let date = localCalendar.date(from: noon) else { return original }
        return localCalendar.startOfDay(for: date)
    }

    /// その時刻がどの日の日の出〜日の入りに含まれるかで昼夜を判定する
    private static func daylight(at date: Date, response: ForecastResponse, calendar: Calendar) -> Bool? {
        // The fallback device calendar is not evidence of the forecast place's time zone.
        guard TimeZone(identifier: response.timezone) != nil else { return nil }
        let timestamp = date.timeIntervalSince1970
        let days = response.daily.time.map { dailyDate($0, timezone: response.timezone, utcOffsetSeconds: response.utcOffsetSeconds) }
        let matches = days.indices.filter { calendar.isDate(days[$0], inSameDayAs: date) }
        guard matches.count == 1, let index = matches.first,
              response.daily.sunrise.indices.contains(index), response.daily.sunset.indices.contains(index),
              let rise = response.daily.sunrise[index], let set = response.daily.sunset[index],
              rise.isFinite, set.isFinite, rise < set,
              calendar.isDate(Date(timeIntervalSince1970: rise), inSameDayAs: date),
              calendar.isDate(Date(timeIntervalSince1970: set), inSameDayAs: date) else { return nil }
        return timestamp >= rise && timestamp <= set
    }
}
