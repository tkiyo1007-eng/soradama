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
    // 登録都市の2026-12-20 10:45 JSTの現在値を再現。前後の時間と日別は独立性の確認用。
    private func winterForecast(code: Int = 51, humidity: Double = 78, zone: String = "Asia/Tokyo") throws -> WeatherBundle {
        let json = """
        {"latitude":36.4,"longitude":138.2,"timezone":"\(zone)",
         "current":{"time":1797731100,"temperature_2m":1,"relative_humidity_2m":\(humidity),"apparent_temperature":0,
         "is_day":1,"precipitation":0.03,"weather_code":\(code),"wind_speed_10m":2,"wind_direction_10m":180,"pressure_msl":1013},
         "hourly":{"time":[1797728400,1797732000,1797735600],"temperature_2m":[1,2,3],
         "weather_code":[51,51,3],"precipitation_probability":[60,70,10],"precipitation":[0.3,0.1,0]},
         "daily":{"time":[1797692400],"weather_code":[51],"temperature_2m_max":[3],"temperature_2m_min":[-2],
         "sunrise":[1797717600],"sunset":[1797750000]}}
        """
        let response = try JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
        return try WeatherService.bundle(from: response)
    }

    @Test("上田市の低温時の霧雨を雪と判定し、時間別・日別や空玉の収集区分は保持")
    func uedaCurrentSnow() throws {
        let weather = try winterForecast()
        #expect(weather.kind == .snow)
        #expect(ForecastOrbAppearance(weather: weather).kind == .snow)
        #expect(weather.hours.map(\.kind) == [.drizzle, .drizzle, .cloudy])
        #expect(weather.hours.map(\.precipitationProbability) == [60, 70, 10])
        #expect(weather.hours.map(\.precipitationMM) == [0.3, 0.1, 0])
        #expect(weather.days.map(\.kind) == [.drizzle])
        #expect(weather.fetchedAt == Date(timeIntervalSince1970: 1797731100))
        let rain = UmbrellaForecast(weather: weather, now: weather.fetchedAt)
        #expect(rain.rainTiming == nil)
        #expect(rain.strength == nil)
    }

    @MainActor @Test("現在値と正時予報が違うときは、別の時刻の天気を混ぜない")
    func currentSnowDoesNotRewriteTheHour() throws {
        for humidity in [78.0, 95, 100] {
            let weather = try winterForecast(humidity: humidity)
            let current = try #require(weather.hours.first)
            let next = try #require(weather.hours.dropFirst().first)
            let card = HourlyForecastCard(weather: weather, degrees: { _ in "" }, now: weather.fetchedAt)
            #expect(card.showsForecastTime(for: current) == (humidity != 100))
            #expect(!card.showsForecastTime(for: next))
            let cached = HourlyForecastCard(weather: weather, degrees: { _ in "" }, now: next.date, live: false)
            #expect(!cached.showsForecastTime(for: next))
        }
    }

    @MainActor @Test("雨雪の境目は断定せず、保存時と傘の案内でも「霧雨」に戻らない")
    func uncertainCurrentPrecipitation() throws {
        for code in [51, 61] {
            let uncertain = try winterForecast(code: code, humidity: 95)
            let data = try JSONEncoder().encode(uncertain)
            let restored = try JSONDecoder().decode(WeatherBundle.self, from: data)
            for weather in [uncertain, restored] {
                #expect(weather.kind == WeatherKind(wmoCode: code))
                #expect(weather.rainIntensity == nil)
                #expect(weather.isRainOrSnow)
                #expect(weather.currentLabel == String(localized: "雨か雪"))
                #expect(weather.currentSymbolName == "cloud.sleet.fill")
                let rain = UmbrellaForecast(weather: weather, now: weather.fetchedAt)
                #expect(rain.rainTiming == nil)
                #expect(rain.strength == nil)
                let message = QuickRainSummary(weather: weather, forecast: rain).message(locale: .current)
                #expect(message.headline.contains(weather.currentLabel))
                #expect(message.label.contains(weather.currentLabel))
                #expect(rain.index.accessibilityText.contains(weather.currentLabel))
            }

            let snow = try winterForecast(code: code)
            #expect(snow.kind == .snow && !snow.isRainOrSnow)
            #expect(snow.rainIntensity == nil)
            let archived = try JSONEncoder().encode(snow)
            let original = try #require(JSONSerialization.jsonObject(with: archived) as? [String: Any])
            #expect(original["rainOrSnow"] == nil)
            #expect(try JSONDecoder().decode(WeatherBundle.self, from: archived).kind == .snow)
        }
    }

    @Test("気温だけで雪にしない。降水・地域・天気コード・湿度の範囲を限定する")
    func currentSnowLimits() throws {
        func phase(_ t: Double, _ rh: Double, code: Int = 51,
                   mm: Double = 0.03) -> WeatherService.CurrentPrecipitation {
            WeatherService.currentPrecipitation(code: code, temperature: t, humidity: rh,
                                                precipitation: mm, timeZoneID: "Asia/Tokyo")
        }
        for code in [51, 53, 55, 61] {
            #expect(phase(1, 78, code: code) == .snow)
            #expect(phase(1, 95, code: code) == .rainOrSnow)
            #expect(phase(1, 100, code: code) == .unchanged)
        }
        for code in [0, 3, 45, 48, 56, 57, 63, 65, 66, 67, 71, 75, 77, 80, 81, 82, 85, 86, 95, 99, 999] {
            #expect(phase(1, 78, code: code) == .unchanged)
        }
        for t in [-1.0, 3.1, 18, .infinity, .nan] { #expect(phase(t, 78) == .unchanged) }
        for rh in [-1.0, 0, 60, 101, .infinity, .nan] { #expect(phase(1, rh) == .unchanged) }
        for mm in [-0.1, 0, .infinity, .nan] { #expect(phase(1, 78, mm: mm) == .unchanged) }
        #expect(phase(0, 100) == .rainOrSnow)
        #expect(phase(1, 79.7) == .snow)
        #expect(phase(1, 79.8) == .rainOrSnow)
        #expect(phase(1, 97.2) == .unchanged)
        #expect(phase(3, 95) == .unchanged)
        let outside = try winterForecast(zone: "Asia/Seoul")
        #expect(outside.kind == .drizzle && !outside.isRainOrSnow)
    }

    @Test("現在の降水コードでのみ雨脚を変え、保存形式と予報区分は変えない")
    func rainDrawingFollowsCurrentCode() throws {
        for code in [0, 51, 61, 63, 65, 80, 81, 82, 95] {
            let response = Self.forecast(currentUV: nil, hourlyUV: nil, code: code)
            let weather = try WeatherService.bundle(from: response)
            #expect(weather.kind == WeatherKind(wmoCode: code))
            #expect(weather.rainIntensity == ([61, 80].contains(code) ? .light :
                [65, 82].contains(code) ? .heavy : nil))
            let data = try JSONEncoder().encode(weather)
            let restored = try JSONDecoder().decode(WeatherBundle.self, from: data)
            #expect(restored.kind == weather.kind && restored.rainIntensity == nil)
        }
    }

    @Test("公開地点の実応答を本体サービスで読み取る", .enabled(if: ProcessInfo.processInfo.environment["SORADAMA_LIVE_WEATHER_QA"] == "1"))
    func livePublicLocationsDecode() async throws {
        let cases: [(Double, Double, String)] = [(35.68, 139.76, "Asia/Tokyo"), (48.85, 2.35, "Europe/Paris")]
        for (latitude, longitude, zone) in cases {
            let weather = try await WeatherService().fetch(latitude: latitude, longitude: longitude, includeYesterday: true)
            #expect(weather.timeZoneID == zone)
            #expect(OrbVoice.highDifference(weather, now: weather.fetchedAt, units: .celsius) != nil)
            #expect(weather.upcomingDays(from: weather.fetchedAt).count <= 10)
            #expect(weather.temperature.isFinite && weather.apparentTemperature.isFinite)
            #expect(!weather.hours.isEmpty && !weather.days.isEmpty)
            let hasRainProbability = weather.hours.contains { PrecipitationProbability.valid($0.precipitationProbability) != nil }
            #expect(hasRainProbability)
            #expect(!HourForecast.amountsByStart(weather.hours).isEmpty)
            let validDays = weather.days.allSatisfy { $0.hasValidTemperatureRange }
            #expect(validDays)
            #expect(WeatherService.hasAcceptableCurrentTime(weather.fetchedAt, relativeTo: .now))
        }
    }
    @Test("日中の取得でも次の端末時刻7〜19時を欠けなく判定し、画面用25件とキャッシュは広げない")
    func nextMorningIncludesLateAfternoon() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let start = try #require(ISO8601DateFormatter().date(from: "2026-12-12T00:00:00+09:00"))
        for hour in [6, 7, 9, 12, 18, 19, 22] {
            let now = start.addingTimeInterval(Double(hour) * 3600)
            let times = (0...48).map { now.timeIntervalSince1970 + Double($0) * 3600 }
            let fire = start.addingTimeInterval((hour < 7 ? 7 : 31) * 3600)
            let last = (hour < 7 ? 19 : 43) - hour
            let primary = Self.forecast(hourlyTimes: times, precipitation: nil)
            var chances: [Double?] = Array(repeating: 10, count: times.count)
            chances[last] = 75
            chances[last + 1] = 100
            let response = WeatherService.merge(primary: primary, supplement: Self.supplement(times: times, precipitation: chances))
            let weather = try WeatherService.bundle(from: response)
            let next = NotificationService.morningForecast(for: weather, now: now, calendar: calendar)
            #expect(next?.fireDate == fire && next?.probability == 75, "取得 \(hour)時")
            #expect(weather.hours.count == 25 && weather.hours.last?.id == 24)
            let stored = try JSONDecoder().decode(WeatherBundle.self, from: JSONEncoder().encode(weather))
            #expect(stored.hours.count == 25)
            if last > 24 {
                #expect(NotificationService.morningForecast(for: stored, now: now, calendar: calendar) == nil)
            }
            chances[last - 1] = nil
            let gap = WeatherService.merge(primary: primary, supplement: Self.supplement(times: times, precipitation: chances))
            let missing = try WeatherService.bundle(from: gap)
            #expect(NotificationService.morningForecast(for: missing, now: now, calendar: calendar) == nil)
        }
    }

    @Test("日別予報は時刻順に並べ、日の出・日の入りは今日の日付から選ぶ")
    func unorderedDailyForecastUsesTodaySunEvents() throws {
        let json = """
        {"latitude":0,"longitude":0,"timezone":"UTC",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[],"temperature_2m":[],"weather_code":[]},
         "daily":{"time":[87400,1000,173800],"weather_code":[1,0,3],"temperature_2m_max":[26,25,27],"temperature_2m_min":[16,15,17],"sunrise":[90000,2000,176000],"sunset":[120000,20000,200000]}}
        """
        let response = try JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
        let bundle = try WeatherService.bundle(from: response)
        #expect(bundle.days.map(\.id) == [1, 0, 2])
        #expect(bundle.days.map(\.tempMax) == [25, 26, 27])
        #expect(bundle.days.map(\.tempMin) == [15, 16, 17])
        #expect(bundle.displaySunrise == Date(timeIntervalSince1970: 2_000))
        #expect(bundle.displaySunset == Date(timeIntervalSince1970: 20_000))

        let missingToday = json.replacingOccurrences(of: "[87400,1000,173800]", with: "[87400,260200,173800]")
        let missingResponse = try JSONDecoder().decode(ForecastResponse.self, from: Data(missingToday.utf8))
        let missing = try WeatherService.bundle(from: missingResponse)
        #expect(missing.displaySunrise == nil && missing.displaySunset == nil)

        let duplicateToday = json.replacingOccurrences(of: "[87400,1000,173800]", with: "[1000,1000,173800]")
        let duplicateResponse = try JSONDecoder().decode(ForecastResponse.self, from: Data(duplicateToday.utf8))
        let duplicate = try WeatherService.bundle(from: duplicateResponse)
        #expect(duplicate.displaySunrise == nil && duplicate.displaySunset == nil)
    }

    @Test("時間別の提供順が乱れても時刻順に並べ、短い配列の影響をその行に限る")
    func unorderedProviderHoursAreSortedWithoutLosingValidRows() throws {
        let json = """
        {"latitude":0,"longitude":0,"timezone":"UTC",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[8200,4600,1000],"temperature_2m":[22,21,20],"weather_code":[3,1,0],"precipitation_probability":[30,20,10]},
         "daily":{"time":[],"weather_code":[],"temperature_2m_max":[],"temperature_2m_min":[],"sunrise":[],"sunset":[]}}
        """
        let complete = try JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
        let sorted = try WeatherService.bundle(from: complete)
        #expect(sorted.hours.map(\.id) == [2, 1, 0])
        #expect(sorted.hours.map(\.temperature) == [20, 21, 22])
        #expect(sorted.hours.map(\.precipitationProbability) == [10, 20, 30])

        let short = json.replacingOccurrences(of: "[22,21,20]", with: "[22,21]")
        let shortResponse = try JSONDecoder().decode(ForecastResponse.self, from: Data(short.utf8))
        let partial = try WeatherService.bundle(from: shortResponse)
        #expect(partial.hours.map(\.id) == [1, 0])
        #expect(partial.hours.map(\.temperature) == [21, 22])

        var object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let reversed = (0..<27).reversed().map { 1_000 + $0 * 3_600 }
        object["hourly"] = ["time": reversed, "temperature_2m": Array(repeating: 20, count: 27),
                            "weather_code": Array(repeating: 0, count: 27)]
        let manyResponse = try JSONDecoder().decode(ForecastResponse.self, from: JSONSerialization.data(withJSONObject: object))
        let limited = try WeatherService.bundle(from: manyResponse)
        #expect(limited.hours.count == 25)
        #expect(limited.hours.first?.date == Date(timeIntervalSince1970: 1_000))
        #expect(limited.hours.last?.date == Date(timeIntervalSince1970: 1_000 + 24 * 3_600))
    }

    @Test("主データの重複時刻は欠測を含んでも両方除き、残りの予報を保つ")
    func duplicateProviderHoursAreOmittedBeforeFilteringMissingValues() throws {
        let json = """
        {"latitude":0,"longitude":0,"timezone":"UTC",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[1000,4600,4600,8200],"temperature_2m":[20,21,22,23],"weather_code":[0,1,3,0],"precipitation_probability":[5,10,90,20]},
         "daily":{"time":[1000],"weather_code":[0],"temperature_2m_max":[25],"temperature_2m_min":[15],"sunrise":[],"sunset":[]}}
        """
        for body in [json, json.replacingOccurrences(of: "[20,21,22,23]", with: "[20,21,null,23]") ] {
            let response = try JSONDecoder().decode(ForecastResponse.self, from: Data(body.utf8))
            let bundle = try WeatherService.bundle(from: response)
            #expect(bundle.hours.map(\.id) == [0, 3])
            #expect(bundle.hours.map(\.temperature) == [20, 23])
            #expect(bundle.days.count == 1)
            #expect(PrecipitationProbability.starting(at: bundle.hours[0].date, in: bundle.hours) == nil)
            #expect(TemperatureChartCard.segmentIDs(for: bundle.hours.map(\.date)) == [0, 1])
        }
    }

    @Test("夏時間終了で現地の同じ時刻が二度現れても、異なる予報は両方残す")
    func repeatedLocalHourIsNotAnIdenticalTimestamp() throws {
        let parser = ISO8601DateFormatter()
        let first = try #require(parser.date(from: "2026-11-01T05:00:00Z"))
        let second = try #require(parser.date(from: "2026-11-01T06:00:00Z"))
        let times = [first.timeIntervalSince1970, second.timeIntervalSince1970]
        let json = """
        {"latitude":40,"longitude":-74,"timezone":"America/New_York",
         "current":{"time":\(times[0]),"temperature_2m":12,"relative_humidity_2m":50,"apparent_temperature":12,"is_day":0,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":\(times),"temperature_2m":[12,13],"weather_code":[0,3],"precipitation":[0.5,12.3]},
         "daily":{"time":[],"weather_code":[],"temperature_2m_max":[],"temperature_2m_min":[],"sunrise":[],"sunset":[]}}
        """
        let primary = try JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
        let supplement = Self.supplement(times: times, precipitation: [30, 70])
        let bundle = try WeatherService.bundle(from: WeatherService.merge(primary: primary, supplement: supplement))
        #expect(bundle.hours.map(\.date) == [first, second])
        #expect(bundle.hours.map(\.temperature) == [12, 13])
        #expect(bundle.hours.map(\.precipitationProbability) == [30, 70])
        #expect(HourForecast.amountsByStart(bundle.hours)[first] == 12.3)
        #expect(HourForecast.amountsByStart(bundle.hours)[second] == nil)
        #expect(ForecastTimeLabels.time(first, in: bundle.timeZone) == ForecastTimeLabels.time(second, in: bundle.timeZone))
        #expect(ForecastTimeLabels.repeatedTimeOffset(first, among: bundle.hours.map(\.date), in: bundle.timeZone) == "UTC-4")
        #expect(ForecastTimeLabels.repeatedTimeOffset(second, among: bundle.hours.map(\.date), in: bundle.timeZone) == "UTC-5")
    }

    @Test("主データ・補完データの重複は傘指数を誤って正常値にしない")
    @MainActor func ambiguousProviderHoursDoNotProduceUmbrellaAdvice() throws {
        let times = (0...12).map { 1_000.0 + Double($0) * 3_600 }
        let duplicateTimes = Array(times.prefix(6)) + [times[5]] + Array(times.dropFirst(6))
        let normal = Self.forecast(hourlyTimes: times, precipitation: nil)
        let normalSupplement = Self.supplement(times: times, precipitation: Array(repeating: 20, count: times.count))
        let ambiguousPrimary = Self.forecast(hourlyTimes: duplicateTimes, precipitation: nil)
        let ambiguousSupplement = Self.supplement(times: duplicateTimes, precipitation: Array(repeating: 20, count: duplicateTimes.count))
        let start = Date(timeIntervalSince1970: 1_000)

        let normalBundle = try WeatherService.bundle(from: WeatherService.merge(primary: normal, supplement: normalSupplement))
        #expect(DetailsGrid.adviceProbability(hours: normalBundle.hours, limit: 10, now: start) == 20)
        for response in [
            WeatherService.merge(primary: ambiguousPrimary, supplement: normalSupplement),
            WeatherService.merge(primary: normal, supplement: ambiguousSupplement)
        ] {
            let bundle = try WeatherService.bundle(from: response)
            let probability = DetailsGrid.adviceProbability(hours: bundle.hours, limit: 10, now: start)
            #expect(probability == nil)
            let view = UmbrellaIndexView(probability: probability)
            #expect(view.valueText == "—")
            #expect(view.accessibilityText == String(localized: "傘指数、情報なし。時間別予報が不足しています"))
            #expect(bundle.temperature == 20)
            #expect(!bundle.days.isEmpty)
        }
    }

    @Test("同じ日付のAPI応答は片方が欠測でも採用しない")
    func duplicateProviderDaysAreOmittedBeforeFilteringMissingValues() throws {
        let json = """
        {"latitude":0,"longitude":0,"timezone":"UTC",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[],"temperature_2m":[],"weather_code":[]},
         "daily":{"time":[1000,1000,87400],"weather_code":[0,null,3],"temperature_2m_max":[25,26,27],"temperature_2m_min":[15,16,17],"sunrise":[],"sunset":[]}}
        """
        for body in [json, json.replacingOccurrences(of: "[1000,1000,87400]", with: "[1000,2000,87400]")] {
            let response = try JSONDecoder().decode(ForecastResponse.self, from: Data(body.utf8))
            let result = try WeatherService.bundle(from: response)
            #expect(result.days.map(\.id) == [2])
        }
    }
    @Test("現在の予報が30分を超えて未来なら採用しない")
    func rejectsFarFutureCurrentWeather() throws {
        let bundle = try WeatherService.bundle(from: Self.forecast(currentUV: nil, hourlyUV: nil))
        let date = bundle.fetchedAt
        #expect(try WeatherService.validatedCurrentTime(bundle, now: date.addingTimeInterval(-1800)).fetchedAt == date)
        #expect(throws: WeatherServiceError.self) {
            try WeatherService.validatedCurrentTime(bundle, now: date.addingTimeInterval(-1801))
        }
        do {
            _ = try WeatherService.validatedCurrentTime(bundle, now: date.addingTimeInterval(-1801))
            Issue.record("未来に大きくずれた天気を採用した")
        } catch {
            #expect((error as? WeatherServiceError) == .currentTimeMismatch)
            #expect(error.soradamaMessage == String(localized: "天気の時刻が合いません。端末の日時を確認して、しばらくしてからもう一度お試しください。"))
        }
        #expect(try WeatherService.validatedCurrentTime(bundle, now: date.addingTimeInterval(60)).fetchedAt == date)
    }
    @Test("新規応答は6時間ちょうどまで採用し、それを超えたら拒否する")
    func rejectsOldCurrentWeatherAtSixHourBoundary() throws {
        let bundle = try WeatherService.bundle(from: Self.forecast(currentUV: nil, hourlyUV: nil))
        let date = bundle.fetchedAt
        #expect(try WeatherService.validatedCurrentTime(bundle, now: date.addingTimeInterval(6 * 3600)).fetchedAt == date)
        #expect(throws: WeatherServiceError.outdatedCurrentWeather) {
            try WeatherService.validatedCurrentTime(bundle, now: date.addingTimeInterval(6 * 3600 + 1))
        }
    }
    @Test("未知の天気コードをくもりに置き換えない")
    func unknownWeatherCodesDoNotInventClouds() throws {
        let json = """
        {"latitude":0,"longitude":0,"timezone":"UTC",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[1000,4600,8200],"temperature_2m":[20,21,22],"weather_code":[0,52,3]},
         "daily":{"time":[1000,87400,173800],"weather_code":[0,999,3],"temperature_2m_max":[25,26,27],"temperature_2m_min":[15,16,17],"sunrise":[],"sunset":[]}}
        """
        var object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let response = try JSONDecoder().decode(ForecastResponse.self, from: JSONSerialization.data(withJSONObject: object))
        let bundle = try WeatherService.bundle(from: response)
        #expect(bundle.kind == .clear)
        #expect(bundle.hours.map(\.id) == [0, 2])
        #expect(bundle.days.map(\.id) == [0, 2])

        var current = try #require(object["current"] as? [String: Any])
        current["weather_code"] = 999
        object["current"] = current
        let unknownCurrent = try JSONDecoder().decode(ForecastResponse.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(throws: WeatherServiceError.self) {
            try WeatherService.bundle(from: unknownCurrent)
        }
        #expect(WeatherKind(wmoCode: 97) == .thunderstorm)
        #expect(WeatherKind(wmoCode: 98) == nil)
    }

    @Test("不正な昼夜コードを夜として扱わない")
    func invalidDayNightFlagDoesNotInventNight() throws {
        let json = """
        {"latitude":0,"longitude":0,"timezone":"UTC",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[],"temperature_2m":[],"weather_code":[]},
         "daily":{"time":[],"weather_code":[],"temperature_2m_max":[],"temperature_2m_min":[],"sunrise":[],"sunset":[]}}
        """
        var object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        var current = try #require(object["current"] as? [String: Any])
        for flag in [-1, 0, 1, 2] {
            current["is_day"] = flag
            object["current"] = current
            let response = try JSONDecoder().decode(ForecastResponse.self, from: JSONSerialization.data(withJSONObject: object))
            if flag == 0 || flag == 1 {
                #expect(try WeatherService.bundle(from: response).isDay == (flag == 1))
            } else {
                #expect(throws: WeatherServiceError.self) { try WeatherService.bundle(from: response) }
            }
        }
    }

    @Test("整数表示できない天気の数値でクラッシュしない")
    func unrepresentableWeatherValuesAreUnavailable() throws {
        let json = """
        {"latitude":0,"longitude":0,"timezone":"UTC",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013,"uv_index":1e100},
         "hourly":{"time":[1000,4600,8200],"temperature_2m":[20,1e100,22],"weather_code":[0,1,3],"uv_index":[1e100,1,1]},
         "daily":{"time":[1000,87400,173800],"weather_code":[0,1,3],"temperature_2m_max":[25,1e100,27],"temperature_2m_min":[15,16,17],"sunrise":[],"sunset":[]}}
        """
        var object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let response = try JSONDecoder().decode(ForecastResponse.self, from: JSONSerialization.data(withJSONObject: object))
        let bundle = try WeatherService.bundle(from: response)
        #expect(bundle.hours.map(\.id) == [0, 2])
        #expect(bundle.days.map(\.id) == [0, 2])
        #expect(bundle.uvIndex == nil)

        let original = try #require(object["current"] as? [String: Any])
        for key in ["temperature_2m", "apparent_temperature", "relative_humidity_2m", "wind_speed_10m"] {
            var current = original
            current[key] = 1e100
            object["current"] = current
            let invalid = try JSONDecoder().decode(ForecastResponse.self, from: JSONSerialization.data(withJSONObject: object))
            #expect(throws: WeatherServiceError.self) { try WeatherService.bundle(from: invalid) }
        }
        // 元の単位ではIntに入っても、華氏やmphへの変換後に入らない場合。
        for (key, value) in [("temperature_2m", 6e18), ("wind_speed_10m", 5e18)] {
            var current = original
            current[key] = value
            object["current"] = current
            let invalid = try JSONDecoder().decode(ForecastResponse.self, from: JSONSerialization.data(withJSONObject: object))
            #expect(throws: WeatherServiceError.self) { try WeatherService.bundle(from: invalid) }
        }
    }

    @Test("通信制限と不正な応答は原因を断定しない案内を返す")
    func errorsAvoidInventingCauses() {
        #expect(URLError(.dataNotAllowed).soradamaMessage == String(localized: "モバイルデータ通信を利用できません。通信設定をご確認ください。"))
        #expect(WeatherServiceError.badResponse.soradamaMessage == String(localized: "天気データの取得に失敗しました。しばらくしてからお試しください。"))
        #expect(URLError(.notConnectedToInternet).soradamaMessage == String(localized: "インターネットに接続されていません。通信環境をご確認ください。"))
    }

    @Test("日の出・日の入りのnullは他の日の予報を妨げない")
    func nullSunEventsPreserveForecastAndDayAlignment() throws {
        let raw = """
        {"latitude":0,"longitude":0,"timezone":"UTC",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[4600,91000,177400],"temperature_2m":[20,21,22],"weather_code":[0,1,3]},
         "daily":{"time":[1000,87400,173800],"weather_code":[0,1,3],"temperature_2m_max":[25,26,27],"temperature_2m_min":[15,16,17],"sunrise":[2000,88400,174800],"sunset":[8000,94400,180800]}}
        """
        for field in ["sunrise", "sunset"] {
            for index in 0...2 {
                var object = try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
                var daily = try #require(object["daily"] as? [String: Any])
                var values = try #require(daily[field] as? [Any])
                values[index] = NSNull()
                daily[field] = values
                object["daily"] = daily
                let response = try JSONDecoder().decode(ForecastResponse.self, from: JSONSerialization.data(withJSONObject: object))
                let bundle = try WeatherService.bundle(from: response)
                #expect(bundle.temperature == 20)
                #expect(bundle.days.map(\.id) == [0, 1, 2])
                #expect(bundle.hours.map(\.id) == [0, 1, 2])
                #expect(bundle.hours.map(\.isDay) == (0...2).map { $0 != index })
                #expect(bundle.hours.map(\.hasKnownDaylight) == (0...2).map { $0 != index })
                #expect((bundle.displaySunrise == nil) == (index == 0))
                #expect((bundle.displaySunset == nil) == (index == 0))
                let restored = try JSONDecoder().decode(WeatherBundle.self, from: JSONEncoder().encode(bundle))
                #expect(restored.hours.map(\.hasKnownDaylight) == bundle.hours.map(\.hasKnownDaylight))
                #expect(restored.displaySunrise == bundle.displaySunrise)
                #expect(restored.displaySunset == bundle.displaySunset)
            }
        }
    }

    @Test("昼夜は同じ現地日の有効な日の出入りが一組ある場合だけ判定する")
    func hourlyDaylightRequiresUnambiguousLocalSunEvents() throws {
        let raw = """
        {"latitude":0,"longitude":0,"timezone":"UTC",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[1500,4600,9000],"temperature_2m":[20,21,22],"weather_code":[0,1,3],"precipitation_probability":[10,80,20]},
         "daily":{"time":[1000],"weather_code":[0],"temperature_2m_max":[25],"temperature_2m_min":[15],"sunrise":[2000],"sunset":[8000]}}
        """
        var object = try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        func bundle(_ object: [String: Any]) throws -> WeatherBundle {
            try WeatherService.bundle(from: JSONDecoder().decode(ForecastResponse.self, from: JSONSerialization.data(withJSONObject: object)))
        }
        let normal = try bundle(object)
        #expect(normal.hours.map(\.hasKnownDaylight) == [true, true, true])
        #expect(normal.hours.map(\.isDay) == [false, true, false])
        object["timezone"] = "Invalid/Zone"
        #expect(throws: WeatherServiceError.badResponse) { try bundle(object) }
        object["timezone"] = "UTC"
        var daily = try #require(object["daily"] as? [String: Any])
        for pair in [([8000], [2000]), ([2000], [2000]), ([2000], [94000])] {
            daily["sunrise"] = pair.0
            daily["sunset"] = pair.1
            object["daily"] = daily
            let invalid = try bundle(object)
            #expect(invalid.hours.allSatisfy { !$0.hasKnownDaylight })
            #expect(invalid.hours.map(\.precipitationProbability) == [10, 80, 20])
        }
        daily["time"] = [1000, 1200]
        daily["sunrise"] = [2000, 2000]
        daily["sunset"] = [8000, 8000]
        object["daily"] = daily
        #expect(try bundle(object).hours.allSatisfy { !$0.hasKnownDaylight })
    }

    @Test("予報の一部が欠測でも正常な時刻と日付を保つ")
    func missingForecastEntriesDoNotDiscardWholeResponse() throws {
        let json = """
        {"latitude":37.1,"longitude":138.2,"timezone":"Asia/Tokyo",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[1000,4600,8200],"temperature_2m":[20,21,22],"weather_code":[0,null,3]},
         "daily":{"time":[1000,87400,173800],"weather_code":[0,null,3],"temperature_2m_max":[25,26,27],"temperature_2m_min":[15,16,17],"sunrise":[],"sunset":[]}}
        """
        let response = try JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
        let result = try WeatherService.bundle(from: response)
        #expect(result.hours.map(\.id) == [0, 2])
        #expect(result.hours.map(\.temperature) == [20, 22])
        #expect(result.days.map(\.id) == [0, 2])
        #expect(result.days.map(\.tempMax) == [25, 27])
        #expect(result.days[1].date.timeIntervalSince(result.days[0].date) == 172800)
    }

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
            let bundle = try WeatherService.bundle(from: merged)
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = try #require(TimeZone(identifier: zone)); formatter.dateFormat = "yyyy-MM-dd"
            #expect(bundle.days.map { formatter.string(from: $0.date) } == expected, "\(zone)")
            let today = try #require(formatter.date(from: expected[0]))
            #expect(bundle.dayForecast(for: today)?.id == 0)
            #expect(bundle.upcomingDays(from: today).count == count)
        }
    }

    @Test("夏時間の切替日も時間別予報の現地日付で昼夜を判定する")
    func hourlyDaylightUsesLocalDateAcrossDaylightSaving() throws {
        let formatter = ISO8601DateFormatter()
        func timestamp(_ value: String) throws -> Int {
            Int(try #require(formatter.date(from: value)).timeIntervalSince1970)
        }
        let cases = [
            ("America/New_York", -18000, "2026-11-01T05:00:00Z", "2026-11-01T04:00:00Z", "2026-11-01T11:30:00Z", "2026-11-01T21:00:00Z"),
            ("Australia/Sydney", 39600, "2026-10-03T13:00:00Z", "2026-10-03T14:00:00Z", "2026-10-03T19:30:00Z", "2026-10-04T07:00:00Z")
        ]
        for (zone, offset, dailyTime, current, sunrise, sunset) in cases {
            let now = try timestamp(current)
            let rise = try timestamp(sunrise)
            let set = try timestamp(sunset)
            let times = [now + 1800, rise + 1800, set + 1800]
            let json = """
            {"latitude":0,"longitude":0,"timezone":"\(zone)","utc_offset_seconds":\(offset),
             "current":{"time":\(now),"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":0,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
             "hourly":{"time":\(times),"temperature_2m":[20,21,22],"weather_code":[0,0,0]},
             "daily":{"time":[\(try timestamp(dailyTime))],"weather_code":[0],"temperature_2m_max":[25],"temperature_2m_min":[15],"sunrise":[\(rise)],"sunset":[\(set)]}}
            """
            let response = try JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
            let hours = try WeatherService.bundle(from: response).hours
            #expect(hours.map(\.hasKnownDaylight) == [true, true, true], "\(zone)")
            #expect(hours.map(\.isDay) == [false, true, false], "\(zone)")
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
                let bundle = try WeatherService.bundle(from: response)
                let expected = Array(times.filter { $0 >= now.timeIntervalSince1970 - 1800 }.prefix(25))
                let actual = bundle.upcomingHours(from: now).map { $0.date.timeIntervalSince1970 }
                #expect(actual == expected, "従来の30分基準の予報を増減しない")
                #expect(bundle.hours.contains { $0.date == start }, "現在の時間は別途保持する")
                #expect(bundle.hours.count == (minute <= 30 ? 25 : 26))
            }
        }
    }

    @Test("気温や天気コードの欠測は対応する行だけ省く")
    func missingForecastFieldsPreserveOtherRows() throws {
        let raw = """
        {"latitude":37.1,"longitude":138.2,"timezone":"Asia/Tokyo",
         "current":{"time":1000,"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[1000,4600,8200],"temperature_2m":[20,21,22],"weather_code":[0,1,3]},
         "daily":{"time":[1000,87400,173800],"weather_code":[0,1,3],"temperature_2m_max":[25,26,27],"temperature_2m_min":[15,16,17],"sunrise":[],"sunset":[]}}
        """
        for (section, field) in [("hourly", "temperature_2m"), ("hourly", "weather_code"), ("daily", "weather_code"), ("daily", "temperature_2m_max"), ("daily", "temperature_2m_min")] {
            var object = try #require(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
            var values = try #require(object[section] as? [String: Any])
            var entries = try #require(values[field] as? [Any])
            entries[1] = NSNull(); values[field] = entries; object[section] = values
            let bytes = try JSONSerialization.data(withJSONObject: object)
            let response = try JSONDecoder().decode(ForecastResponse.self, from: bytes)
            let bundle = try WeatherService.bundle(from: response)
            if section == "hourly" {
                #expect(bundle.hours.map(\.id) == [0, 2], "欠測: \(field)")
                #expect(bundle.days.map(\.id) == [0, 1, 2])
            } else {
                #expect(bundle.hours.map(\.id) == [0, 1, 2])
                #expect(bundle.days.map(\.id) == [0, 2], "欠測: \(field)")
            }
        }
    }

    @Test("今日の予報が欠測なら最高・最低を現在気温で補わない")
    func missingTodayHighLowStayUnavailable() throws {
        let now = Date().timeIntervalSince1970
        let json = """
        {"latitude":0,"longitude":0,"timezone":"UTC",
         "current":{"time":\(now),"temperature_2m":20,"relative_humidity_2m":50,"apparent_temperature":20,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[],"temperature_2m":[],"weather_code":[]},
         "daily":{"time":[\(now)],"weather_code":[null],"temperature_2m_max":[null],"temperature_2m_min":[null],"sunrise":[],"sunset":[]}}
        """
        let response = try JSONDecoder().decode(ForecastResponse.self, from: Data(json.utf8))
        let bundle = try WeatherService.bundle(from: response)
        #expect(bundle.temperature == 20)
        #expect(bundle.todayMax == nil)
        #expect(bundle.todayMin == nil)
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

    @Test("補完側の重複時刻は順序や欠測に関係なくその時刻だけ欠測にする")
    func mergeRejectsAmbiguousSupplementTimes() {
        let primary = Self.forecast(hourlyTimes: [1_000, 4_600, 8_200], precipitation: nil)
        let times: [Double] = [1_000, 4_600, 4_600, 8_200]
        let cases: [[Double?]] = [[10, 20, 90, 30], [10, 90, 20, 30], [10, nil, 90, 30], [10, 20]]
        for values in cases {
            let merged = WeatherService.merge(primary: primary, supplement: Self.supplement(times: times, precipitation: values))
            let probabilities = merged.hourly.precipitationProbability
            #expect(probabilities?.count == 3)
            #expect(probabilities?[0] == 10)
            #expect(probabilities?[1] == nil)
            #expect(probabilities?[2] == (values.count == 4 ? 30 : nil))
            #expect(merged.hourly.temperature == primary.hourly.temperature)
            #expect(merged.hourly.weatherCode == primary.hourly.weatherCode)
        }
    }

    @Test("重複した補完時刻では紫外線・視程・日別降水確率も欠測にする")
    func mergeRejectsAmbiguousSupplementMetrics() throws {
        let primary = Self.forecast(hourlyTimes: [1_000, 4_600], precipitation: nil)
        let json = """
        {"hourly":{"time":[1000,1000,4600],"precipitation_probability":[10,20,30],
                   "uv_index":[1,5,2],"visibility":[1000,2000,3000]},
         "daily":{"time":[1000,1000],"precipitation_probability_max":[10,90]}}
        """
        let supplement = try JSONDecoder().decode(WeatherService.SupplementResponse.self, from: Data(json.utf8))
        let merged = WeatherService.merge(primary: primary, supplement: supplement)
        #expect(merged.hourly.precipitationProbability?[0] == nil)
        #expect(merged.hourly.uvIndex?[0] == nil)
        #expect(merged.hourly.visibility?[0] == nil)
        #expect(merged.hourly.precipitationProbability?[1] == 30)
        #expect(merged.hourly.uvIndex?[1] == 2)
        #expect(merged.hourly.visibility?[1] == 3000)
        #expect(merged.daily.precipitationProbabilityMax?[0] == nil)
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
    func uvMissingStaysNil() throws {
        let bundle = try WeatherService.bundle(from: Self.forecast(currentUV: nil, hourlyUV: nil))
        #expect(bundle.uvIndex == nil)
    }

    @Test("UVが current に無くても直近の毎時データがあれば使う")
    func uvFallsBackToNearestHour() throws {
        // current.time は毎時の先頭と同じ時刻なので、添字 0 が最も近い
        let bundle = try WeatherService.bundle(from: Self.forecast(currentUV: nil, hourlyUV: [4.5, 6, 7]))
        #expect(bundle.uvIndex == 4.5)
    }

    @Test("直近の毎時時刻が重複すると紫外線・視程を補完せず、現在の紫外線は残す")
    func duplicateNearestHourDoesNotInventCurrentValues() throws {
        let times: [Double] = [1_000, 1_000]
        let cases: [[Double?]] = [[1, 9], [nil, 9], [9, nil]]
        for uvValues in cases {
            let response = Self.forecast(currentUV: nil, hourlyUV: uvValues, currentTime: 1_000,
                                         hourlyTimes: times, hourlyVisibility: [1_000, 9_000])
            let bundle = try WeatherService.bundle(from: response)
            #expect(bundle.uvIndex == nil)
            #expect(bundle.visibility == nil)
        }
        let current = Self.forecast(currentUV: 7, hourlyUV: [1, 9], currentTime: 1_000,
                                    hourlyTimes: times, hourlyVisibility: [1_000, 9_000])
        let currentBundle = try WeatherService.bundle(from: current)
        #expect(currentBundle.uvIndex == 7)
        #expect(currentBundle.visibility == nil)
    }

    @Test("直近の毎時データが null なら欠測のまま")
    func uvNearestHourNullStaysNil() throws {
        let bundle = try WeatherService.bundle(from: Self.forecast(currentUV: nil, hourlyUV: [nil, 6, 7]))
        #expect(bundle.uvIndex == nil)
    }

    @Test("UVが 0 のときは 0 のまま(夜の 0 は欠測ではない)")
    func uvZeroIsKept() throws {
        let bundle = try WeatherService.bundle(from: Self.forecast(currentUV: 0, hourlyUV: [5, 6, 7]))
        #expect(bundle.uvIndex == 0)
    }

    @Test("現在時刻から離れた毎時値をUVと視程に使わない")
    func distantHourlyValuesStayMissing() throws {
        for current in [ -801.0, 2_801.0, 12_000.0 ] {
            let bundle = try WeatherService.bundle(from: Self.forecast(
                currentUV: nil, hourlyUV: [4.5], currentTime: current,
                hourlyTimes: [1_000], hourlyVisibility: [15_000]
            ))
            #expect(bundle.uvIndex == nil, "current=\(current)")
            #expect(bundle.visibility == nil, "current=\(current)")
        }
    }

    @Test("近い毎時値とcurrentのUVは保持する")
    func nearbyHourlyAndCurrentValuesRemainAvailable() throws {
        for current in [ -800.0, 1_000.0, 2_800.0 ] {
            let bundle = try WeatherService.bundle(from: Self.forecast(
                currentUV: nil, hourlyUV: [0], currentTime: current,
                hourlyTimes: [1_000], hourlyVisibility: [15_000]
            ))
            #expect(bundle.uvIndex == 0, "current=\(current)")
            #expect(bundle.visibility == 15_000, "current=\(current)")
        }
        let current = try WeatherService.bundle(from: Self.forecast(
            currentUV: 7, hourlyUV: [4.5], currentTime: 12_000,
            hourlyTimes: [1_000], hourlyVisibility: [15_000]
        ))
        #expect(current.uvIndex == 7)
        #expect(current.visibility == nil)
    }

    @Test("同じ日の出・日の入りは時刻として表示せず、保存形式は維持する")
    func identicalSunEventsAreNotPresentedAsTimes() throws {
        let response = Self.forecast(currentUV: nil, hourlyUV: nil, sunriseTime: 1_000, sunsetTime: 1_000)
        let bundle = try WeatherService.bundle(from: response)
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
    func distinctSunEventsRemainAvailable() throws {
        let bundle = try WeatherService.bundle(from: Self.forecast(currentUV: nil, hourlyUV: nil))
        #expect(bundle.hasDistinctSunEvents)
        #expect(bundle.displaySunrise == bundle.sunrise)
        #expect(bundle.displaySunset == bundle.sunset)
    }

    @Test("日の出と日の入りが同時刻のとき、その時刻だけ昼と判定しない")
    func coincidentSunEventsDoNotInventDaylight() throws {
        let response = Self.forecast(currentUV: nil, hourlyUV: nil, sunriseTime: 1_000, sunsetTime: 1_000)
        let bundle = try WeatherService.bundle(from: response)
        #expect(bundle.hours.first?.isDay == false)
    }

    @Test("日の出か日の入りの欠測を現在時刻として表示しない")
    func partialSunEventsStayUnavailableAfterCoding() throws {
        for (missingRise, missingSet) in [(true, false), (false, true), (true, true)] {
            let response = Self.forecast(currentUV: nil, hourlyUV: nil, currentTime: 2_000,
                                         missingSunrise: missingRise, missingSunset: missingSet)
            let bundle = try WeatherService.bundle(from: response)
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
                                 missingSunrise: Bool = false, missingSunset: Bool = false, code: Int = 0) -> ForecastResponse {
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
            "apparent_temperature": 20, "is_day": 1, "precipitation": 0, "weather_code": \(code),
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
