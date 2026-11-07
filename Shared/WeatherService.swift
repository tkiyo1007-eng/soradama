import Foundation

enum WeatherServiceError: LocalizedError {
    case badURL
    case badResponse

    var errorDescription: String? {
        switch self {
        case .badURL:      return String(localized: "リクエストの生成に失敗しました。")
        case .badResponse: return String(localized: "天気データの取得に失敗しました。通信環境をご確認ください。")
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
            return String(localized: "モバイルデータ通信が使えない設定になっています。設定をご確認ください。")
        default:
            return String(localized: "天気データの取得に失敗しました。通信環境をご確認ください。")
        }
    }
}

struct WeatherService {
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    /// 気象庁(JMA)モデルのカバー範囲(日本近域)。この範囲内では
    /// グローバルモデルより精度の高い JMA MSM/GSM を主モデルに使う。
    /// 緯度だけで判定すると、同じ緯度帯の海外(アテネなど)まで拾ってしまうので
    /// 経度も必ず見る。テストから呼べるようにしてある。
    static func usesJMAModel(latitude: Double, longitude: Double) -> Bool {
        (20.0...47.5).contains(latitude) && (122.0...154.0).contains(longitude)
    }

    func fetch(latitude: Double, longitude: Double) async throws -> WeatherBundle {
        let useJMA = Self.usesJMAModel(latitude: latitude, longitude: longitude)

        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        var queryItems: [URLQueryItem] = [
            .init(name: "latitude", value: String(latitude)),
            .init(name: "longitude", value: String(longitude)),
            .init(name: "current", value: "temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,weather_code,wind_speed_10m,wind_direction_10m,pressure_msl,uv_index"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,uv_index,visibility"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,precipitation_probability_max"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime"),
            .init(name: "forecast_days", value: "10"),
            .init(name: "wind_speed_unit", value: "ms"),
        ]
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
            return Self.bundle(from: Self.merge(primary: primary, supplement: supplement))
        }

        let decoded: ForecastResponse = try await request(url)
        return Self.bundle(from: decoded)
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
            for (index, time) in times.enumerated() where index < values.count {
                lookup[time] = values[index]
            }
            return targetTimes.map { lookup[$0] ?? nil }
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
            visibility: aligned(supplement.hourly.visibility, times: supplement.hourly.time, to: primary.hourly.time)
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

    static func bundle(from response: ForecastResponse) -> WeatherBundle {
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
        let hourly = response.hourly
        for index in hourly.time.indices {
            let date = Date(timeIntervalSince1970: hourly.time[index])
            let isOriginal = date >= originalCutoff
            let isCurrentHour = currentHour?.contains(date) == true
            guard (isOriginal && originalCount < 25) || (!isOriginal && isCurrentHour) else { continue }
            guard index < hourly.temperature.count, index < hourly.weatherCode.count else { break }
            let probability = hourly.precipitationProbability?.indices.contains(index) == true
                ? hourly.precipitationProbability?[index] : nil
            hours.append(HourForecast(
                id: index,
                date: date,
                temperature: hourly.temperature[index],
                kind: WeatherKind(wmoCode: hourly.weatherCode[index]),
                isDay: Self.isDaytime(date, response: response),
                precipitationProbability: probability ?? nil
            ))
            if isOriginal { originalCount += 1 }
        }

        var days: [DayForecast] = []
        let daily = response.daily
        for index in daily.time.indices {
            guard index < daily.weatherCode.count,
                  index < daily.temperatureMax.count,
                  index < daily.temperatureMin.count else { break }
            let probability = daily.precipitationProbabilityMax?.indices.contains(index) == true
                ? daily.precipitationProbabilityMax?[index] : nil
            days.append(DayForecast(
                id: index,
                date: Self.dailyDate(daily.time[index], timezone: response.timezone, utcOffsetSeconds: response.utcOffsetSeconds),
                kind: WeatherKind(wmoCode: daily.weatherCode[index]),
                tempMax: daily.temperatureMax[index],
                tempMin: daily.temperatureMin[index],
                precipitationProbability: probability ?? nil
            ))
        }

        // UV / 視程は現在時刻から30分以内の毎時データで補完する。
        // 時刻に欠けがある場合、遠い値を現在の情報として表示しない。
        // 見つからなければ欠測(nil)のまま渡す。0 は正常な値。
        let nearestHourIndex = hourly.time.indices.min { lhs, rhs in
            abs(hourly.time[lhs] - response.current.time) < abs(hourly.time[rhs] - response.current.time)
        }
        var uv: Double? = response.current.uvIndex
        var visibility: Double?
        if let index = nearestHourIndex,
           abs(hourly.time[index] - response.current.time) <= 1800 {
            if uv == nil, let values = hourly.uvIndex, values.indices.contains(index) {
                uv = values[index]
            }
            if let values = hourly.visibility, values.indices.contains(index) {
                visibility = values[index]
            }
        }

        // 旧形式のキャッシュは2つの日時を必須としている。片方でも欠ける場合は
        // 同じ日時を入れて一組の欠測とし、表示側が実際の時刻として扱わないようにする。
        let sunrise: Date
        let sunset: Date
        if let rise = daily.sunrise.first, let set = daily.sunset.first {
            sunrise = Date(timeIntervalSince1970: rise)
            sunset = Date(timeIntervalSince1970: set)
        } else {
            sunrise = now
            sunset = now
        }

        return WeatherBundle(
            fetchedAt: now,
            timeZoneID: response.timezone,
            temperature: response.current.temperature,
            apparentTemperature: response.current.apparentTemperature,
            kind: WeatherKind(wmoCode: response.current.weatherCode),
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
            days: days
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
    private static func isDaytime(_ date: Date, response: ForecastResponse) -> Bool {
        let timestamp = date.timeIntervalSince1970
        for index in response.daily.sunrise.indices where index < response.daily.sunset.count {
            if response.daily.sunrise[index] != response.daily.sunset[index],
               timestamp >= response.daily.sunrise[index] && timestamp <= response.daily.sunset[index] {
                return true
            }
        }
        return false
    }
}
