import Testing
import Foundation
@testable import AuroraWeather

/// 天気APIのレスポンス解析まわり。
///
/// 日本国内では気象庁(JMA)モデルで予報を取っているが、
/// **JMA は降水確率・UV指数・視程を返さない**（実データで確認済み）。
/// そこでグローバルモデルへ並行リクエストを投げ、時刻をキーにして補完している。
///
/// ここが壊れると傘指数と洗濯指数が丸ごと消える。しかも「取得はできている」ので
/// エラーにはならず、ただ数値が出なくなるだけという気づきにくい壊れ方をする。
struct WeatherServiceTests {

    @Test("日別予報の日時は提供元の現地日付と夏時間切替前後で一致する")
    func dailyDatesFollowProviderAcrossDaylightSaving() throws {
        let cases: [(String, Int, [Int], [String])] = [
            ("Australia/Sydney", 39600, [1790773200,1790859600,1790946000,1791032400,1791118800,1791205200,1791291600,1791378000],
             ["2026-10-01","2026-10-02","2026-10-03","2026-10-04","2026-10-05","2026-10-06","2026-10-07","2026-10-08"]),
            ("America/New_York", -18000, [1793336400,1793422800,1793509200,1793595600,1793682000,1793768400],
             ["2026-10-30","2026-10-31","2026-11-01","2026-11-02","2026-11-03","2026-11-04"])
        ]
        for (zone, offset, times, expected) in cases {
            let count = times.count
            let json = """
            {"latitude":0,"longitude":0,"timezone":"\(zone)","utc_offset_seconds":\(offset),
             "current":{"time":\(times[0]),"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
             "hourly":{"time":[],"temperature_2m":[],"weather_code":[]},
             "daily":{"time":\(times),"weather_code":\(Array(repeating: 0, count: count)),"temperature_2m_max":\(Array(repeating: 25, count: count)),"temperature_2m_min":\(Array(repeating: 15, count: count)),"sunrise":[],"sunset":[]}}
            """
            let response = try JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
            #expect(response.utcOffsetSeconds == offset)
            let merged = WeatherService.merge(primary: response, supplement: Self.supplement(times: [Double(times[0])], precipitation: [nil]))
            #expect(merged.utcOffsetSeconds == offset)
            let bundle = WeatherService.bundle(from: merged)
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = try #require(TimeZone(identifier: zone)); formatter.dateFormat = "yyyy-MM-dd"
            #expect(bundle.days.map { formatter.string(from: $0.date) } == expected, "\(zone)")
            let today = try #require(formatter.date(from: expected[0]))
            #expect(bundle.dayForecast(for: today)?.id == 0)
            #expect(bundle.upcomingDays(from: today).count == count)
        }
    }

    @Test("日別の時差情報が無い場合と通常日は従来の日時を保つ")
    func dailyDatePreservesLegacyAndOrdinaryTimes() {
        let timestamp = 1791118800.0
        let original = Date(timeIntervalSince1970: timestamp)
        #expect(WeatherService.dailyDate(timestamp, timezone: "Australia/Sydney", utcOffsetSeconds: nil) == original)
        #expect(WeatherService.dailyDate(timestamp, timezone: "unknown/zone", utcOffsetSeconds: 39600) == original)
        #expect(WeatherService.dailyDate(timestamp, timezone: "Australia/Sydney", utcOffsetSeconds: 999999) == original)
        let normal = 1791205200.0
        #expect(WeatherService.dailyDate(normal, timezone: "Australia/Sydney", utcOffsetSeconds: 39600) == Date(timeIntervalSince1970: normal))
    }

    @Test("30分を過ぎても現在の時間を保持し、従来の未来側25件を削らない")
    func currentHourAndFutureRange() throws {
        for zone in ["Asia/Tokyo", "Asia/Kathmandu", "America/New_York"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zone))
            let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 10)))
            let times = (-1...25).map { start.addingTimeInterval(Double($0) * 3600).timeIntervalSince1970 }
            let temperatures = times.map { _ in 20 }
            let codes = times.map { _ in 0 }
            let probabilities = times.map { _ in 10 }
            for minute in [0, 29, 30, 31, 59] {
                let now = start.addingTimeInterval(Double(minute) * 60)
                let json = """
                {"latitude":0,"longitude":0,"timezone":"\(zone)",
                 "current":{"time":\(now.timeIntervalSince1970),"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
                 "hourly":{"time":\(times),"temperature_2m":\(temperatures),"weather_code":\(codes),"precipitation_probability":\(probabilities)},
                 "daily":{"time":[\(start.timeIntervalSince1970)],"weather_code":[0],"temperature_2m_max":[25],"temperature_2m_min":[15],"sunrise":[\(start.timeIntervalSince1970)],"sunset":[\(start.addingTimeInterval(43200).timeIntervalSince1970)]}}
                """
                let response = try JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
                let bundle = WeatherService.bundle(from: response)
                let expected = Array(times.filter { $0 >= now.timeIntervalSince1970 - 1800 }.prefix(25))
                let actual = bundle.upcomingHours(from: now).map { $0.date.timeIntervalSince1970 }
                #expect(actual == expected, "従来の30分基準の予報を増減しない")
                #expect(bundle.hours.contains { $0.date == start }, "現在の時間は別途保持する")
                #expect(bundle.hours.count == (minute <= 30 ? 25 : 26))
            }
        }
    }

    // MARK: - 補完(merge)

    /// 時刻が完全に一致する、いちばん素直なケース。
    @Test("JMAに無い降水確率がグローバルモデルから補われる")
    func mergeFillsMissingPrecipitation() {
        let times: [Double] = [1_000, 4_600, 8_200]
        let primary = Self.forecast(hourlyTimes: times, precipitation: nil)
        let supplement = Self.supplement(times: times, precipitation: [10, 50, 90])

        let merged = WeatherService.merge(primary: primary, supplement: supplement)

        #expect(merged.hourly.precipitationProbability?.compactMap { $0 } == [10, 50, 90])
        // 補完で上書きしてはいけないもの(JMA 側の予報)がそのまま残ること
        #expect(merged.hourly.temperature == primary.hourly.temperature)
        #expect(merged.hourly.weatherCode == primary.hourly.weatherCode)
    }

    /// 補完側の時刻が1時間ずれている場合。
    /// 添字で合わせていると、ここで全部1時間ずれた値が入ってしまう。
    @Test("時刻がずれている値は取り込まない(添字ではなく時刻で引く)")
    func mergeMatchesByTimeNotIndex() {
        let primaryTimes: [Double] = [1_000, 4_600, 8_200]
        // 補完側は 3_600 秒(1時間)後ろにずれている
        let supplementTimes: [Double] = [4_600, 8_200, 11_800]
        let primary = Self.forecast(hourlyTimes: primaryTimes, precipitation: nil)
        let supplement = Self.supplement(times: supplementTimes, precipitation: [50, 90, 20])

        let merged = WeatherService.merge(primary: primary, supplement: supplement)
        let values = merged.hourly.precipitationProbability

        // 先頭(1_000)は補完側に無いので nil のまま。ここに 50 が入ったらずれている
        #expect(values?[0] == nil, "時刻が無い枠に、ずれた値が入り込んでいる")
        #expect(values?[1] == 50)
        #expect(values?[2] == 90)
    }

    /// グローバルモデルへのリクエストが失敗しても、予報自体は表示できないといけない。
    @Test("補完が取れなくても本体の予報は残る")
    func mergeSurvivesMissingSupplement() {
        let times: [Double] = [1_000, 4_600]
        let primary = Self.forecast(hourlyTimes: times, precipitation: nil)

        let merged = WeatherService.merge(primary: primary, supplement: nil)

        #expect(merged.hourly.time == times)
        #expect(merged.hourly.temperature.count == times.count)
        #expect(merged.hourly.precipitationProbability == nil)
    }

    /// 補完側のほうが配列が短いことがある(提供期間の違い)。
    /// 添字アクセスしていると範囲外でクラッシュする。
    @Test("補完側が短くてもクラッシュしない")
    func mergeHandlesShorterSupplement() {
        let primaryTimes: [Double] = [1_000, 4_600, 8_200, 11_800]
        let primary = Self.forecast(hourlyTimes: primaryTimes, precipitation: nil)
        let supplement = Self.supplement(times: [1_000, 4_600], precipitation: [30, 40])

        let merged = WeatherService.merge(primary: primary, supplement: supplement)
        let values = merged.hourly.precipitationProbability

        #expect(values?.count == primaryTimes.count)
        #expect(values?[0] == 30)
        #expect(values?[3] == nil)
    }

    // MARK: - JMA モデルを使う範囲

    /// 日本近域だけ JMA モデルを指定する。範囲を間違えると、
    /// 海外で「日本の気象庁モデル」を要求してしまい予報が壊れる。
    @Test("日本近域だけ気象庁モデルを使う")
    func jmaCoverage() {
        #expect(WeatherService.usesJMAModel(latitude: 35.68, longitude: 139.76))   // 東京
        #expect(WeatherService.usesJMAModel(latitude: 26.21, longitude: 127.68))   // 那覇
        #expect(WeatherService.usesJMAModel(latitude: 43.06, longitude: 141.35))   // 札幌
        #expect(!WeatherService.usesJMAModel(latitude: 51.50, longitude: -0.12))   // ロンドン
        #expect(!WeatherService.usesJMAModel(latitude: 37.77, longitude: -122.41)) // サンフランシスコ
        // 緯度だけ日本と重なる地点で誤判定しないこと
        #expect(!WeatherService.usesJMAModel(latitude: 37.98, longitude: 23.72))   // アテネ
    }

    // MARK: - UV 指数の欠測

    /// 0 は「弱い」という正常値なので、取れなかったときに 0 を入れると
    /// 欠測が夜の 0 と見分けられなくなる。欠測は nil のまま画面へ渡す。
    @Test("UVが current にも毎時にも無ければ欠測(nil)のまま、0 にしない")
    func uvMissingStaysNil() {
        let bundle = WeatherService.bundle(from: Self.forecast(currentUV: nil, hourlyUV: nil))
        #expect(bundle.uvIndex == nil)
    }

    @Test("UVが current に無くても直近の毎時データがあれば使う")
    func uvFallsBackToNearestHour() {
        // current.time は毎時の先頭と同じ時刻なので、添字 0 が最も近い
        let bundle = WeatherService.bundle(from: Self.forecast(currentUV: nil, hourlyUV: [4.5, 6, 7]))
        #expect(bundle.uvIndex == 4.5)
    }

    @Test("直近の毎時データが null なら欠測のまま")
    func uvNearestHourNullStaysNil() {
        let bundle = WeatherService.bundle(from: Self.forecast(currentUV: nil, hourlyUV: [nil, 6, 7]))
        #expect(bundle.uvIndex == nil)
    }

    @Test("UVが 0 のときは 0 のまま(夜の 0 は欠測ではない)")
    func uvZeroIsKept() {
        let bundle = WeatherService.bundle(from: Self.forecast(currentUV: 0, hourlyUV: [5, 6, 7]))
        #expect(bundle.uvIndex == 0)
    }

    @Test("現在時刻から離れた毎時値をUVと視程に使わない")
    func distantHourlyValuesStayMissing() {
        for current in [ -801.0, 2_801.0, 12_000.0 ] {
            let bundle = WeatherService.bundle(from: Self.forecast(
                currentUV: nil, hourlyUV: [4.5], currentTime: current,
                hourlyTimes: [1_000], hourlyVisibility: [15_000]
            ))
            #expect(bundle.uvIndex == nil, "current=\(current)")
            #expect(bundle.visibility == nil, "current=\(current)")
        }
    }

    @Test("近い毎時値とcurrentのUVは保持する")
    func nearbyHourlyAndCurrentValuesRemainAvailable() {
        for current in [ -800.0, 1_000.0, 2_800.0 ] {
            let bundle = WeatherService.bundle(from: Self.forecast(
                currentUV: nil, hourlyUV: [0], currentTime: current,
                hourlyTimes: [1_000], hourlyVisibility: [15_000]
            ))
            #expect(bundle.uvIndex == 0, "current=\(current)")
            #expect(bundle.visibility == 15_000, "current=\(current)")
        }
        let current = WeatherService.bundle(from: Self.forecast(
            currentUV: 7, hourlyUV: [4.5], currentTime: 12_000,
            hourlyTimes: [1_000], hourlyVisibility: [15_000]
        ))
        #expect(current.uvIndex == 7)
        #expect(current.visibility == nil)
    }

    @Test("同じ日の出・日の入りは時刻として表示せず、保存形式は維持する")
    func identicalSunEventsAreNotPresentedAsTimes() throws {
        let response = Self.forecast(currentUV: nil, hourlyUV: nil, sunriseTime: 1_000, sunsetTime: 1_000)
        let bundle = WeatherService.bundle(from: response)
        #expect(!bundle.hasDistinctSunEvents)
        #expect(bundle.displaySunrise == nil)
        #expect(bundle.displaySunset == nil)
        let data = try JSONEncoder().encode(bundle)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["sunrise"] != nil && json["sunset"] != nil)
        let decoded = try JSONDecoder().decode(WeatherBundle.self, from: data)
        #expect(decoded.sunrise == bundle.sunrise && decoded.sunset == bundle.sunset)
        #expect(decoded.displaySunrise == nil && decoded.displaySunset == nil)
    }

    @Test("異なる日の出・日の入りはそのまま表示する")
    func distinctSunEventsRemainAvailable() {
        let bundle = WeatherService.bundle(from: Self.forecast(currentUV: nil, hourlyUV: nil))
        #expect(bundle.hasDistinctSunEvents)
        #expect(bundle.displaySunrise == bundle.sunrise)
        #expect(bundle.displaySunset == bundle.sunset)
    }

    @Test("日の出と日の入りが同時刻のとき、その時刻だけ昼と判定しない")
    func coincidentSunEventsDoNotInventDaylight() {
        let response = Self.forecast(currentUV: nil, hourlyUV: nil, sunriseTime: 1_000, sunsetTime: 1_000)
        let bundle = WeatherService.bundle(from: response)
        #expect(bundle.hours.first?.isDay == false)
    }

    @Test("日の出か日の入りの欠測を現在時刻として表示しない")
    func partialSunEventsStayUnavailableAfterCoding() throws {
        for (missingRise, missingSet) in [(true, false), (false, true), (true, true)] {
            let response = Self.forecast(currentUV: nil, hourlyUV: nil, currentTime: 2_000,
                                         missingSunrise: missingRise, missingSunset: missingSet)
            let bundle = WeatherService.bundle(from: response)
            #expect(bundle.displaySunrise == nil && bundle.displaySunset == nil)
            let saved = try JSONEncoder().encode(bundle)
            let restored = try JSONDecoder().decode(WeatherBundle.self, from: saved)
            #expect(restored.displaySunrise == nil && restored.displaySunset == nil)
        }
    }

    // MARK: - 補助

    /// UV の有無を切り替えられる版。current と毎時の uv_index を別々に指定する。
    private static func forecast(currentUV: Double?, hourlyUV: [Double?]?, currentTime: Double = 1_000,
                                 hourlyTimes: [Double] = [1_000, 4_600, 8_200],
                                 hourlyVisibility: [Double?]? = nil,
                                 sunriseTime: Double? = nil, sunsetTime: Double? = nil,
                                 missingSunrise: Bool = false, missingSunset: Bool = false) -> ForecastResponse {
        let times = hourlyTimes
        let sunriseArray: [Double] = missingSunrise ? [] : [sunriseTime ?? times[0]]
        let sunsetArray: [Double] = missingSunset ? [] : [sunsetTime ?? (times[0] + 43_200)]
        let currentPart = currentUV.map { ", \"uv_index\": \($0)" } ?? ""
        let hourlyPart = hourlyUV.map { values -> String in
            let parts = values.map { $0.map { String($0) } ?? "null" }.joined(separator: ",")
            return ", \"uv_index\": [\(parts)]"
        } ?? ""
        let visibilityPart = hourlyVisibility.map { values -> String in
            let parts = values.map { $0.map { String($0) } ?? "null" }.joined(separator: ",")
            return ", \"visibility\": [\(parts)]"
        } ?? ""
        let json = """
        {
          "latitude": 35.68, "longitude": 139.76, "timezone": "Asia/Tokyo",
          "current": {
            "time": \(currentTime), "temperature_2m": 20, "relative_humidity_2m": 50,
            "apparent_temperature": 20, "is_day": 1, "precipitation": 0, "weather_code": 0,
            "wind_speed_10m": 3, "wind_direction_10m": 180, "pressure_msl": 1013\(currentPart)
          },
          "hourly": {
            "time": \(times),
            "temperature_2m": \(times.map { _ in 20.0 }),
            "weather_code": \(times.map { _ in 0 })\(hourlyPart)\(visibilityPart)
          },
          "daily": {
            "time": [\(times[0])],
            "weather_code": [0], "temperature_2m_max": [25], "temperature_2m_min": [15],
            "sunrise": \(sunriseArray), "sunset": \(sunsetArray)
          }
        }
        """
        return try! JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
    }

    private static func forecast(hourlyTimes: [Double], precipitation: [Double?]?) -> ForecastResponse {
        let json = """
        {
          "latitude": 35.68, "longitude": 139.76, "timezone": "Asia/Tokyo",
          "current": {
            "time": \(hourlyTimes[0]), "temperature_2m": 20, "relative_humidity_2m": 50,
            "apparent_temperature": 20, "is_day": 1, "precipitation": 0, "weather_code": 0,
            "wind_speed_10m": 3, "wind_direction_10m": 180, "pressure_msl": 1013
          },
          "hourly": {
            "time": \(hourlyTimes),
            "temperature_2m": \(hourlyTimes.map { _ in 20.0 }),
            "weather_code": \(hourlyTimes.map { _ in 0 })
          },
          "daily": {
            "time": [\(hourlyTimes[0])],
            "weather_code": [0], "temperature_2m_max": [25], "temperature_2m_min": [15],
            "sunrise": [\(hourlyTimes[0])], "sunset": [\(hourlyTimes[0] + 43_200)]
          }
        }
        """
        return try! JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
    }

    private static func supplement(times: [Double], precipitation: [Double?]) -> WeatherService.SupplementResponse {
        let parts: [String] = precipitation.map { value in
            guard let value else { return "null" }
            return String(value)
        }
        let values = parts.joined(separator: ",")
        let json = """
        {
          "hourly": { "time": \(times), "precipitation_probability": [\(values)] },
          "daily": { "time": [\(times[0])], "precipitation_probability_max": [50] }
        }
        """
        return try! JSONDecoder().decode(WeatherService.SupplementResponse.self, from: Data(json.utf8))
    }
}
