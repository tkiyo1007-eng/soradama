import Testing
import Foundation
@testable import AuroraWeather

/// 天気まわりの純粋ロジック。
/// ここに並んでいるのは、いずれも過去に実際やらかして修正した箇所で、
/// 画面を見ただけでは間違いに気づきにくいものばかり。
struct WeatherLogicTests {

    @Test("夜の晴れ玉には夜の一言を選ぶ")
    func clearNightOrbUsesNightLines() {
        let nightLines = Set([String(localized: "静かな夜の玉ができました"),
                              String(localized: "今日は星がよく見えそう"),
                              String(localized: "夜空がひときわ澄んでいます")])
        for day in 1...31 {
            let orb = DailyOrb(dateKey: String(format: "2026-07-%02d", day), kind: .clear,
                               tempMax: 25, tempMin: 18, humidity: 60,
                               precipProbability: 0, placeName: "QA", timeOfDay: .night)
            #expect(nightLines.contains(OrbVoice.line(for: orb)))
        }
    }

    @Test("霧雨の玉で傘の大きさを保証しない")
    func drizzleOrbDoesNotPromiseSmallUmbrella() {
        for day in 1...31 {
            let orb = DailyOrb(dateKey: String(format: "2026-07-%02d", day), kind: .drizzle,
                               tempMax: 25, tempMin: 18, humidity: 90,
                               precipProbability: 80, placeName: "QA")
            let line = OrbVoice.line(for: orb)
            #expect(!line.contains("傘は軽め") && !line.localizedCaseInsensitiveContains("small umbrella should do"))
        }
    }

    @Test("高温の雨玉に晴れと断定する一言を付けない")
    func hotRainOrbDoesNotClaimSunshine() {
        var seen = Set<String>()
        for day in 1...31 {
            let orb = DailyOrb(dateKey: String(format: "2026-07-%02d", day), kind: .rain,
                               tempMax: 35, tempMin: 25, humidity: 90,
                               precipProbability: 90, placeName: "QA")
            let line = OrbVoice.line(for: orb)
            seen.insert(line)
            #expect(!line.contains("晴れ") && !line.localizedCaseInsensitiveContains("sunny"))
        }
        #expect(seen.count >= 2)
    }

    @Test("曇りや霧で降水予報が一部だけあるときは、その確率を伝える")
    func comingPrecipitationDoesNotClaimCurrentSunshine() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let snow = [HourForecast(id: 0, date: now.addingTimeInterval(3600), temperature: 1, kind: .snow,
                                 isDay: true, precipitationProbability: 89.6)]
        for kind in [WeatherKind.cloudy, .fog] {
            let weather = WeatherBundle(fetchedAt: now, timeZoneID: "Asia/Tokyo", temperature: 5,
                                        apparentTemperature: 4, kind: kind, isDay: true,
                                        humidity: 90, windSpeed: 2, windDirection: 0, pressure: 1010,
                                        uvIndex: nil, visibility: nil, sunrise: now, sunset: now,
                                        hours: snow, days: [])
            let line = try #require(Self.homeVoice(for: weather, now: now))
            #expect(line == String(localized: "今後10時間に、降水確率\(90)%の時間帯があります"))
        }
    }

    @Test("雨通知は不正な確率を除き有効な50%以上を選ぶ")
    func rainNotificationRejectsInvalidProbability() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func hour(_ id: Int, _ probability: Double?, _ offset: Double) -> HourForecast {
            HourForecast(id: id, date: now.addingTimeInterval(offset), temperature: 20, kind: .clear, isDay: true, precipitationProbability: probability)
        }
        let hours = [hour(0, .infinity, 3600), hour(1, 101, 7200), hour(2, 49, 10800), hour(3, 50, 14400)]
        let candidate = NotificationService.rainCandidate(hours: hours, now: now)
        #expect(candidate?.hour.id == 3)
        #expect(candidate?.probability == 50)
        #expect(NotificationService.rainCandidate(hours: [hour(0, .nan, 3600)], now: now) == nil)
    }

    @Test("雨通知は同じ時刻の矛盾や欠測を採用せず、別の有効な時刻を選ぶ")
    func rainNotificationRejectsDuplicateTimes() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func hour(_ id: Int, _ probability: Double?, _ offset: TimeInterval) -> HourForecast {
            HourForecast(id: id, date: now.addingTimeInterval(offset), temperature: 20, kind: .clear, isDay: true, precipitationProbability: probability)
        }
        for duplicate in [hour(1, 0, 7200), hour(1, nil, 7200)] {
            let ambiguous = [hour(0, 90, 7200), duplicate]
            #expect(NotificationService.rainCandidate(hours: ambiguous, now: now) == nil)
            let later = hour(2, 60, 10800)
            #expect(NotificationService.rainCandidate(hours: ambiguous + [later], now: now)?.hour.id == 2)
            #expect(NotificationService.rainCandidate(hours: [later] + Array(ambiguous.reversed()), now: now)?.hour.id == 2)
        }
    }

    @Test("雨通知は直前1時間の開始より30分前に予約できる予報を選ぶ")
    func rainNotificationUsesIntervalStart() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func hour(_ id: Int, _ offset: Double) -> HourForecast {
            HourForecast(id: id, date: now.addingTimeInterval(offset), temperature: 20, kind: .clear, isDay: true, precipitationProbability: 70)
        }
        #expect(NotificationService.rainCandidate(hours: [hour(0, 3600), hour(1, 5400)], now: now) == nil)
        let candidate = NotificationService.rainCandidate(hours: [hour(3, 4 * 3600), hour(2, 2 * 3600)], now: now)
        #expect(candidate?.hour.id == 2)
        #expect(candidate?.start == now.addingTimeInterval(3600))
        #expect(candidate?.start.addingTimeInterval(-1800) == now.addingTimeInterval(1800))
        #expect(NotificationService.rainCandidate(hours: [hour(4, 13 * 3600)], now: now) == nil)
    }

    @Test("雨通知は50%と予約可能な時間の境界を守る")
    func rainNotificationThresholdAndWindowBoundaries() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func forecast(_ probability: Double, startsAfter seconds: TimeInterval) -> HourForecast {
            HourForecast(id: 0, date: now.addingTimeInterval(seconds + 3600), temperature: 20,
                         kind: .rain, isDay: true, precipitationProbability: probability)
        }
        #expect(NotificationService.rainCandidate(hours: [forecast(49.9, startsAfter: 3600)], now: now) == nil)
        #expect(NotificationService.rainCandidate(hours: [forecast(50, startsAfter: 3600)], now: now) != nil)
        #expect(NotificationService.rainCandidate(hours: [forecast(50, startsAfter: 1800)], now: now) == nil)
        #expect(NotificationService.rainCandidate(hours: [forecast(50, startsAfter: 1801)], now: now) != nil)
        #expect(NotificationService.rainCandidate(hours: [forecast(50, startsAfter: 12 * 3600 - 1)], now: now) != nil)
        #expect(NotificationService.rainCandidate(hours: [forecast(50, startsAfter: 12 * 3600)], now: now) == nil)
    }

    @Test("雨通知の日英書式は地点・時間帯・確率を正しい順で表示する")
    func rainNotificationLocalizedFormat() throws {
        let key = "%@では%@〜%@の降水確率は%lld%%です。"
        let englishPath = try #require(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try #require(Bundle(path: englishPath))
        let format = english.localizedString(forKey: key, value: nil, table: nil)
        #expect(format != key)
        let en = String(format: format, "Tokyo", "8:00 AM", "9:00 AM", Int64(70))
        #expect(en == "Tokyo: 70% chance of precipitation from 8:00 AM to 9:00 AM.")
        let ja = String(format: key, "東京", "8:00", "9:00", Int64(70))
        #expect(ja == "東京では8:00〜9:00の降水確率は70%です。")
    }

    @Test("朝の傘案内は欠測や不正値が混じると判断しない")
    func morningNotificationRequiresValidProbabilities() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func hour(_ id: Int, _ probability: Double?) -> HourForecast {
            HourForecast(id: id, date: now.addingTimeInterval(Double(id) * 3600), temperature: 20, kind: .clear, isDay: true, precipitationProbability: probability)
        }
        let end = now.addingTimeInterval(7200)
        #expect(NotificationService.morningProbability(hours: [hour(1, 0), hour(2, 100)], from: now, through: end) == 100)
        for invalid: Double? in [nil, -1, 101, .nan, .infinity, -.infinity] {
            #expect(NotificationService.morningProbability(hours: [hour(1, 0), hour(2, invalid)], from: now, through: end) == nil)
        }
    }

    @Test("朝の傘案内は12時間を連続して覆う予報が必要")
    func morningNotificationRequiresContinuousCoverage() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let hours = (1...12).map { i in
            HourForecast(id: i, date: start.addingTimeInterval(Double(i) * 3600), temperature: 20, kind: .clear, isDay: true, precipitationProbability: 0)
        }
        let end = start.addingTimeInterval(12 * 3600)
        #expect(NotificationService.morningProbability(hours: hours, from: start, through: end) == 0)
        #expect(NotificationService.morningProbability(hours: Array(hours.dropFirst()), from: start, through: end) == nil)
        #expect(NotificationService.morningProbability(hours: hours.enumerated().filter { $0.offset != 5 }.map(\.element), from: start, through: end) == nil)
        #expect(NotificationService.morningProbability(hours: Array(hours.dropLast()), from: start, through: end) == nil)
    }

    @Test("朝の傘案内は直前1時間の確率を期間に重ねて判定する")
    func morningNotificationUsesPrecedingHour() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func hour(_ index: Int, _ probability: Double) -> HourForecast {
            HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600), temperature: 20, kind: .clear, isDay: true, precipitationProbability: probability)
        }
        let end = start.addingTimeInterval(12 * 3600)
        let base = (1...12).map { hour($0, $0 == 12 ? 80 : 10) }
        #expect(NotificationService.morningProbability(hours: [hour(0, 100)] + base + [hour(13, 100)], from: start, through: end) == 80)
        #expect(NotificationService.morningProbability(hours: Array(base.dropLast()), from: start, through: end) == nil)
        let halfHourStart = start.addingTimeInterval(1800)
        let halfHourEnd = end.addingTimeInterval(1800)
        #expect(NotificationService.morningProbability(hours: base + [hour(13, 90)], from: halfHourStart, through: halfHourEnd) == 90)
        #expect(NotificationService.morningProbability(hours: base, from: halfHourStart, through: halfHourEnd) == nil)
    }

    // MARK: - 傘指数・洗濯指数が見る時間の窓

    /// 「今日1日の最大降水確率」を見ていたせいで、深夜の雨予報のせいで
    /// 日中ずっと高い数値のままになり「あてにならない」と言われた。
    /// 直近N時間の最大値を返すことを固定する。
    @Test("直近N時間の最大降水確率だけを見る")
    func maxPrecipitationWithinHours() {
        let now = Date()
        var hours: [HourForecast] = []
        for index in 0..<24 {
            // 3時間後に30%、20時間後(=深夜)に90%
            var probability: Double = 0
            if index == 3 { probability = 30 }
            if index == 20 { probability = 90 }
            hours.append(HourForecast(
                id: index,
                date: now.addingTimeInterval(Double(index) * 3600),
                temperature: 20,
                kind: .clear,
                isDay: true,
                precipitationProbability: probability
            ))
        }
        let bundle = Self.bundle(hours: hours)

        #expect(bundle.maxPrecipitationProbability(withinHours: 10) == 30,
                "直近10時間なのに、20時間後の90%を拾ってしまっている")
        #expect(bundle.maxPrecipitationProbability(withinHours: 24) == 90)
    }

    @Test("降水確率が1件も無ければ nil")
    func maxPrecipitationWithNoData() {
        let now = Date()
        var hours: [HourForecast] = []
        for index in 0..<5 {
            hours.append(HourForecast(id: index, date: now.addingTimeInterval(Double(index) * 3600),
                                      temperature: 20, kind: .clear, isDay: true,
                                      precipitationProbability: nil))
        }
        #expect(Self.bundle(hours: hours).maxPrecipitationProbability(withinHours: 5) == nil)
    }

    @Test("オフライン予報は過去の時間と昨日を表示対象から除く")
    func cachedForecastsExcludePastPeriods() throws {
        let now = Date()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let today = calendar.startOfDay(for: now)
        let hours = [
            HourForecast(id: 0, date: now.addingTimeInterval(-3 * 3600), temperature: 18, kind: .clear, isDay: true, precipitationProbability: 0),
            HourForecast(id: 1, date: now.addingTimeInterval(-10 * 60), temperature: 19, kind: .clear, isDay: true, precipitationProbability: 0),
            HourForecast(id: 2, date: now.addingTimeInterval(3600), temperature: 20, kind: .clear, isDay: true, precipitationProbability: 0),
        ]
        let days = [
            DayForecast(id: 0, date: try #require(calendar.date(byAdding: .day, value: -1, to: today)), kind: .clear, tempMax: 17, tempMin: 9, precipitationProbability: 0),
            DayForecast(id: 1, date: today, kind: .partlyCloudy, tempMax: 21, tempMin: 11, precipitationProbability: 10),
            DayForecast(id: 2, date: try #require(calendar.date(byAdding: .day, value: 1, to: today)), kind: .rain, tempMax: 19, tempMin: 12, precipitationProbability: 70),
        ]
        let bundle = WeatherBundle(
            fetchedAt: now.addingTimeInterval(-3 * 3600),
            timeZoneID: "UTC",
            temperature: 19,
            apparentTemperature: 19,
            kind: .clear,
            isDay: true,
            humidity: 50,
            windSpeed: 3,
            windDirection: 180,
            pressure: 1013,
            uvIndex: 2,
            visibility: 10_000,
            sunrise: today,
            sunset: today.addingTimeInterval(43_200),
            hours: hours,
            days: days
        )

        #expect(bundle.upcomingHours(from: now).map(\.id) == [1, 2])
        #expect(bundle.upcomingDays(from: now).map(\.id) == [1, 2])
        #expect(bundle.dayForecast(for: now)?.id == 1)
    }

    // MARK: - 空玉の一言と傘の案内

    @Test("傘の案内で伝えられる10時間以内の降水は一言に重ねない")
    func voiceDefersToCompleteUmbrellaForecast() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let hours = (1...10).map { index in
            HourForecast(id: index, date: now.addingTimeInterval(Double(index) * 3600),
                         temperature: 23, kind: .clear, isDay: true,
                         precipitationProbability: index == 10 ? 60 : 10)
        }
        #expect(Self.homeVoice(for: Self.bundle(hours: hours), now: now) == nil)
    }

    @Test("同時刻で食い違う降水確率を一言に使わない")
    func voiceIgnoresAmbiguousPrecipitation() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let duplicates = [90.0, 0.0].enumerated().map { index, probability in
            HourForecast(id: index, date: now.addingTimeInterval(3600), temperature: 20,
                         kind: .clear, isDay: true, precipitationProbability: probability)
        }
        #expect(Self.homeVoice(for: Self.bundle(hours: duplicates), now: now) == String(localized: "今日の空を、ひと玉に"))
    }

    @Test("予報が足りないときは一日中の晴れを約束しない")
    func voiceIsNeutralWhenForecastIsIncomplete() {
        #expect(Self.homeVoice(for: Self.bundle(hours: [])) == String(localized: "今日の空を、ひと玉に"))
    }

    @Test("時間が飛んだ先の雨を12時間以内の予報に含めない")
    func distantRainIsNotWithinTwelveHours() {
        let now = Date()
        let hours = [
            HourForecast(id: 0, date: now, temperature: 20, kind: .clear, isDay: true, precipitationProbability: 0),
            HourForecast(id: 1, date: now.addingTimeInterval(14 * 3600), temperature: 20, kind: .clear, isDay: true, precipitationProbability: 90)
        ]
        let weather = Self.bundle(hours: hours)
        #expect(weather.maxPrecipitationProbability(withinHours: 12, now: now) == nil)
        #expect(Self.homeVoice(for: weather, now: now) == String(localized: "今日の空を、ひと玉に"))
    }

    @Test("一言の降水確率は直前1時間と対象期間の重なりで判定する")
    func voiceProbabilityUsesPrecedingIntervals() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func hour(_ i: Int, _ probability: Double) -> HourForecast {
            HourForecast(id: i, date: now.addingTimeInterval(Double(i) * 3600), temperature: 20, kind: .clear, isDay: true, precipitationProbability: probability)
        }
        let hours = [hour(0, 100)] + (1...12).map { hour($0, $0 == 12 ? 80 : 0) } + [hour(13, 100)]
        let bundle = Self.bundle(hours: hours)
        #expect(bundle.maxPrecipitationProbability(withinHours: 12, now: now) == 80)
        #expect(bundle.hasCompletePrecipitationForecast(withinHours: 12, now: now))
        let laterRain = try #require(Self.homeVoice(for: bundle, now: now))
        #expect(laterRain == String(localized: "10〜12時間後に、降水確率\(80)%の時間帯があります"))
        let truncated = Self.bundle(hours: Array(hours.dropLast(2)))
        #expect(!truncated.hasCompletePrecipitationForecast(withinHours: 12, now: now))
        #expect(bundle.maxPrecipitationProbability(withinHours: 12, now: now.addingTimeInterval(1800)) == 100)
    }

    @Test("雨の対象時間が過ぎると一言も現在の予報に合わせて変わる")
    func voiceChangesWhenRainWindowPasses() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let hours = (0...25).map { index in
            HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600),
                         temperature: 20, kind: .clear, isDay: true,
                         precipitationProbability: index == 1 ? 80 : 0)
        }
        let weather = Self.bundle(hours: hours)
        let during = Self.homeVoice(for: weather, now: start)
        let after = try #require(Self.homeVoice(for: weather, now: start.addingTimeInterval(3600)))
        #expect(during == nil)
        #expect(!after.contains("%"))
        #expect(weather.hasCompletePrecipitationForecast(withinHours: 12, now: start.addingTimeInterval(3600)))
    }

    /// 逆に、本当に一日晴れているときは晴れの一言のままであること。
    @Test("雨の気配がなければ晴れの一言のまま")
    func voiceStaysSunnyWhenDry() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var hours: [HourForecast] = []
        for index in 0..<24 {
            hours.append(HourForecast(
                id: index, date: now.addingTimeInterval(Double(index) * 3600),
                temperature: 23, kind: .clear, isDay: true,
                precipitationProbability: 5
            ))
        }
        let line = try #require(Self.homeVoice(for: Self.bundle(hours: hours), now: now))
        #expect([String(localized: "澄んだ空が広がっています"), String(localized: "今日の玉、とびきり透明です"),
                 String(localized: "すっきり晴れた空です")].contains(line))
    }

    @Test("前日差は地点の暦・表示単位で計算し、欠測や重複、日付をまたいだデータでは出さない")
    func yesterdayHighComparison() throws {
        // New York, the midnight just after a 23-hour day.
        let date = try #require(ISO8601DateFormatter().date(from: "2026-03-09T04:10:00Z"))
        let yesterday = date.addingTimeInterval(-23 * 3600)
        func day(_ date: Date, _ high: Double) -> DayForecast {
            DayForecast(id: 0, date: date, kind: .clear, tempMax: high, tempMin: 0, precipitationProbability: 0)
        }
        let today = day(date, 7)
        let prior = day(yesterday, 12)
        func sample(_ days: [DayForecast], feels: Double = 3, rain: Double? = 0) -> WeatherBundle {
            let hours = (0...12).map { i in
                HourForecast(id: i, date: date.addingTimeInterval(Double(i) * 3600), temperature: 7,
                             kind: .clear, isDay: true, precipitationProbability: rain)
            }
            return WeatherBundle(fetchedAt: date, timeZoneID: "America/New_York", temperature: 5,
                                 apparentTemperature: feels, kind: .clear, isDay: true, humidity: 50,
                                 windSpeed: 3, windDirection: 90, pressure: 1013, uvIndex: nil, visibility: nil,
                                 sunrise: date, sunset: date, hours: hours, days: days)
        }
        let weather = sample([today, prior])
        #expect(OrbVoice.highDifference(weather, now: date, units: .celsius) == -5)
        #expect(OrbVoice.highDifference(weather, now: date, units: .fahrenheit) == -9)
        #expect(OrbVoice.highDifference(weather, now: yesterday, units: .celsius) == nil)
        #expect(weather.upcomingDays(from: date).count == 1)
        for days in [[today], [prior], [today, prior, prior], [today, day(yesterday, .nan)], [today, day(yesterday, -4)]] {
            #expect(OrbVoice.highDifference(sample(days), now: date, units: .celsius) == nil)
        }
        #expect(OrbVoice.highDifference(sample([today, day(yesterday, 7)]), now: date, units: .celsius) == 0)
        #expect(OrbVoice.highDifference(sample([today, day(yesterday, 1)]), now: date, units: .celsius) == 6)
        func advice(_ w: WeatherBundle) -> String? {
            OrbVoice.outingTip(for: w, rain: UmbrellaForecast(weather: w, now: date))
        }
        #expect(advice(weather) == String(localized: "外に出るなら、首元まで暖かく。"))
        #expect(advice(sample([], feels: 32)) == String(localized: "涼しい服装で、飲み物も忘れずに。"))
        #expect(advice(sample([], feels: 13, rain: 80)) == nil)
        #expect(advice(sample([], rain: nil)) == nil)
    }

    // MARK: - 単位換算

    @Test("摂氏・華氏の換算")
    func temperatureConversion() {
        #expect(UnitSystem.celsius.convert(25) == 25)
        #expect(abs(UnitSystem.fahrenheit.convert(0) - 32) < 0.001)
        #expect(abs(UnitSystem.fahrenheit.convert(100) - 212) < 0.001)
    }

    @Test("気温表示は範囲外の保存値を推測せず欠測にする")
    func temperatureDisplayHandlesUnrepresentableValues() {
        #expect(UnitSystem.celsius.degrees(20.5) == "21°")
        #expect(UnitSystem.celsius.degrees(-2.5) == "-3°")
        #expect(UnitSystem.fahrenheit.degrees(0) == "32°")
        for units in [UnitSystem.celsius, .fahrenheit] {
            for value in [Double.nan, .infinity, -.infinity, 1e100, -1e100] {
                #expect(units.degrees(value) == "--°")
            }
            #expect(units.degrees(nil) == "--°")
        }
        #expect(UnitSystem.fahrenheit.degrees(6e18) == "--°")
    }

    /// 華氏を選んだのに風速が m/s のままだったので、まとめて切り替わるようにした。
    @Test("華氏を選ぶと風速・気圧・距離もヤードポンド系になる")
    func unitSystemCoversAllMeasurements() {
        let imperial = UnitSystem.fahrenheit
        #expect(abs(imperial.windSpeed(10) - 22.369) < 0.01)   // m/s → mph
        #expect(abs(imperial.pressure(1013) - 29.91) < 0.01)   // hPa → inHg
        #expect(abs(imperial.distance(1609.344) - 1.0) < 0.001) // m → mile
        #expect(imperial.windSpeedUnit == "mph")
        #expect(imperial.pressureUnit == "inHg")
        #expect(imperial.distanceUnit == "mi")

        let metric = UnitSystem.celsius
        #expect(metric.windSpeed(10) == 10)
        #expect(metric.pressure(1013) == 1013)
        #expect(metric.distance(1000) == 1)
    }

    @Test("初回の単位は端末の地域に合わせる")
    func localeDefaultUnitSystem() {
        #expect(UnitSystem.defaultSystem(for: .us) == .fahrenheit)
        #expect(UnitSystem.defaultSystem(for: .metric) == .celsius)
        #expect(UnitSystem.defaultSystem(for: .uk) == .celsius)
    }

    // MARK: - 風向

    /// 負の角度や NaN が来ると配列外アクセスでクラッシュしていた。
    @Test("風向は負値・360超・NaN でもクラッシュしない")
    func windDirectionIsSafe() {
        let cardinalDirections = [0.0, 90.0, 180.0, 270.0].map(WindCompassView.directionName)
        let expectedDirections = ["北", "東", "南", "西"].map {
            Bundle.main.localizedString(forKey: $0, value: $0, table: nil)
        }
        #expect(cardinalDirections == expectedDirections,
                "0/90/180/270度が北/東/南/西に対応する")
        #expect(WindCompassView.directionName(360) == WindCompassView.directionName(0))
        #expect(WindCompassView.directionName(-90) == WindCompassView.directionName(270))
        #expect(WindCompassView.directionName(450) == WindCompassView.directionName(90))
        #expect(WindCompassView.directionName(.nan) == String(localized: "データなし"))
        #expect(WindCompassView.directionName(.infinity) == String(localized: "データなし"))
    }

    // MARK: - WMO コードの対応

    @Test("WMOコードが天気の種類に正しく対応する")
    func weatherKindFromWMOCode() {
        #expect(WeatherKind(wmoCode: 0) == .clear)
        #expect(WeatherKind(wmoCode: 1) == .clear)        // 「おおむね晴れ」は晴れ扱い
        #expect(WeatherKind(wmoCode: 2) == .partlyCloudy)
        #expect(WeatherKind(wmoCode: 3) == .cloudy)
        #expect(WeatherKind(wmoCode: 45) == .fog)
        #expect(WeatherKind(wmoCode: 61) == .rain)
        #expect(WeatherKind(wmoCode: 71) == .snow)
        #expect(WeatherKind(wmoCode: 95) == .thunderstorm)
    }

    @Test("提供元の全コードと未定義コードを区別する")
    func documentedWeatherCodesAndGaps() {
        // Open-Meteo の WMO Weather interpretation codes。
        let groups: [([Int], WeatherKind)] = [
            ([0, 1], .clear), ([2], .partlyCloudy), ([3], .cloudy),
            ([45, 48], .fog), ([51, 53, 55, 56, 57], .drizzle),
            ([61, 63, 65, 66, 67, 80, 81, 82], .rain),
            ([71, 73, 75, 77, 85, 86], .snow),
            ([95, 96, 97, 99], .thunderstorm),
        ]
        for (codes, expected) in groups {
            for code in codes {
                #expect(WeatherKind(wmoCode: code) == expected, "code: \(code)")
            }
        }
        for code in [-1, 4, 44, 46, 52, 54, 62, 64, 72, 74, 76, 78, 83, 84, 87, 94, 98, 100, 999] {
            #expect(WeatherKind(wmoCode: code) == nil, "code: \(code)")
        }
    }

    // MARK: - 現在地の扱い

    /// 現在地は測位のたびに座標の下位桁が変わる。座標を ID にしていたため
    /// 起動ごとに別ページ扱いになり、キャッシュが永遠にヒットしなかった。
    @Test("現在地は座標が揺れても同じIDになる")
    func currentLocationHasStableID() {
        let first = SavedPlace(name: "現在地", detail: "", latitude: 35.6812, longitude: 139.7671, isCurrentLocation: true)
        let second = SavedPlace(name: "現在地", detail: "", latitude: 35.6813, longitude: 139.7669, isCurrentLocation: true)
        #expect(first.id == second.id, "現在地の座標が少し動いただけで別IDになっている")

        // 検索した地点は座標ごとに別IDのままでよい
        let tokyo = SavedPlace(name: "東京", detail: "", latitude: 35.68, longitude: 139.76)
        let osaka = SavedPlace(name: "大阪", detail: "", latitude: 34.69, longitude: 135.50)
        #expect(tokyo.id != osaka.id)
    }

    // MARK: - 補助

    private static func homeVoice(for weather: WeatherBundle, now: Date = .now) -> String? {
        OrbVoice.line(for: weather, rain: UmbrellaForecast(weather: weather, now: now))
    }

    private static func bundle(hours: [HourForecast]) -> WeatherBundle {
        WeatherBundle(
            fetchedAt: Date(), timeZoneID: "Asia/Tokyo",
            temperature: 20, apparentTemperature: 20, kind: .clear, isDay: true,
            humidity: 50, windSpeed: 3, windDirection: 180, pressure: 1013,
            uvIndex: 3, visibility: 10000,
            sunrise: Date(), sunset: Date(),
            hours: hours, days: []
        )
    }
}

/// 空玉まわり。日付キーとシードは「同じ日は必ず同じ見た目」を支えている。
struct OrbLogicTests {

    @Test("保存された空玉の不正な割合は欠測として表示する") @MainActor
    func invalidOrbPercentagesAreUnavailable() {
        let locale = Locale(identifier: "en_US")
        let missing = String(localized: "情報なし", locale: locale)
        for value: Double? in [nil, .nan, .infinity, -.infinity, -1, 101, 1e100] {
            #expect(OrbCollectionView.percentageText(value, locale: locale) == missing)
        }
        #expect(OrbCollectionView.percentageText(0, locale: locale) == "0%")
        #expect(OrbCollectionView.percentageText(74.9, locale: locale) == "75%")
        #expect(OrbCollectionView.percentageText(100, locale: locale) == "100%")
    }

    @Test("旧版の空玉JSONは追加フィールドが無くても読める")
    func legacyDailyOrbJSONUsesDefaults() throws {
        let json = """
        {
          "2026-07-20": {
            "dateKey": "2026-07-20",
            "kind": "clear",
            "tempMax": 31.5,
            "tempMin": 24.0,
            "humidity": 68.0,
            "precipProbability": 10.0,
            "placeName": "東京"
          }
        }
        """

        let decoded = try JSONDecoder().decode(
            [String: DailyOrb].self,
            from: Data(json.utf8)
        )
        let orb = try #require(decoded["2026-07-20"])

        #expect(orb.isMilestone == false)
        #expect(orb.timeOfDay == .day)
        #expect(orb.hemisphere == .northern)
        #expect(orb.kind == .clear)
        #expect(orb.placeName == "東京")
    }

    @Test("現行の空玉は追加フィールドを往復して保持する")
    func currentDailyOrbRoundTripPreservesFields() throws {
        let original = DailyOrb(
            dateKey: "2026-08-26",
            kind: .thunderstorm,
            tempMax: 29.0,
            tempMin: 22.0,
            humidity: 81.0,
            precipProbability: 75.0,
            placeName: "大阪",
            isMilestone: true,
            timeOfDay: .night,
            hemisphere: .southern
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(DailyOrb.self, from: data)
        let json = String(decoding: data, as: UTF8.self)

        #expect(decoded == original)
        #expect(decoded.isMilestone)
        #expect(decoded.timeOfDay == .night)
        #expect(decoded.hemisphere == .southern)
        #expect(json.contains("\"hemisphere\":\"southern\""))
        #expect(!json.contains("latitude"), "空玉JSONに正確な緯度は保存しない")
    }

    /// `String.hashValue` はプロセスごとに変わるため、再起動で模様が変わってしまった。
    @Test("シードは同じ文字列なら常に同じ値になる")
    func stableSeedIsDeterministic() {
        #expect(stableSeed(for: "2026-08-08") == stableSeed(for: "2026-08-08"))
        #expect(stableSeed(for: "2026-08-08") != stableSeed(for: "2026-08-09"))
    }

    @Test("同じシードなら乱数の並びも同じ")
    func seededRandomIsReproducible() {
        var a = SeededRandom(seed: 12345)
        var b = SeededRandom(seed: 12345)
        for _ in 0..<10 { #expect(a.next() == b.next()) }
        // 0..<1 の範囲に収まる
        var c = SeededRandom(seed: 999)
        for _ in 0..<100 {
            let value = c.next()
            #expect(value >= 0 && value < 1)
        }
    }

    @Test("季節は月から決まる")
    func seasonFromMonth() {
        #expect(Season.of(month: 4) == .spring)
        #expect(Season.of(month: 7) == .summer)
        #expect(Season.of(month: 10) == .autumn)
        #expect(Season.of(month: 1) == .winter)
        #expect(Season.of(month: 12) == .winter)
    }

    @Test("南半球では季節の視覚表現が北半球の半年後になる")
    func southernHemisphereSeasonsAreReversed() {
        #expect(Season.of(month: 4, hemisphere: .southern) == .autumn)
        #expect(Season.of(month: 7, hemisphere: .southern) == .winter)
        #expect(Season.of(month: 10, hemisphere: .southern) == .spring)
        #expect(Season.of(month: 1, hemisphere: .southern) == .summer)
    }

    @Test("緯度は正確な座標を保存せず半球だけに変換する")
    func latitudeDeterminesHemisphere() {
        #expect(Hemisphere.at(latitude: 35.6762) == .northern)
        #expect(Hemisphere.at(latitude: -33.8688) == .southern)
        #expect(Hemisphere.at(latitude: 0) == .northern)
        #expect(Hemisphere.at(latitude: nil) == .northern)
        #expect(Hemisphere.at(latitude: .nan) == .northern)
        #expect(Hemisphere.at(latitude: 91) == .northern)

        #expect(Season.of(month: 7, latitude: -33.8688) == .winter)
        #expect(Season.of(month: 7, latitude: 35.6762) == .summer)
    }

    @Test("空玉の季節だけを半球で反転し二十四節気と月相は保つ")
    func dailyOrbLocalizesOnlyVisualSeason() {
        let northern = DailyOrb(
            dateKey: "2026-07-20",
            kind: .clear,
            tempMax: 30,
            tempMin: 20,
            humidity: 50,
            precipProbability: nil,
            placeName: "Tokyo",
            timeOfDay: .night,
            hemisphere: .northern
        )
        let southern = DailyOrb(
            dateKey: northern.dateKey,
            kind: northern.kind,
            tempMax: northern.tempMax,
            tempMin: northern.tempMin,
            humidity: northern.humidity,
            precipProbability: northern.precipProbability,
            placeName: "Sydney",
            timeOfDay: northern.timeOfDay,
            hemisphere: .southern
        )

        #expect(northern.season == .summer)
        #expect(southern.season == .winter)
        #expect(northern.solarTerm == southern.solarTerm)
        #expect(northern.moonPhase == southern.moonPhase)
        #expect(northern.moonIllumination == southern.moonIllumination)
    }

    @Test("空玉ずかんは天気8種 × 昼夜 の16マス")
    func zukanHasSixteenEntries() {
        #expect(SkyVariant.zukanEntries.count == 16)
        #expect(Set(SkyVariant.zukanEntries).count == 16, "ずかんに重複したマスがある")
        // 朝焼け・夕暮れはマジックアワー枠なので、ずかんの16マスには含めない
        #expect(!SkyVariant.zukanEntries.contains { $0.timeOfDay == .dawn || $0.timeOfDay == .dusk })

        var collected = Set(SkyVariant.zukanEntries)
        collected.insert(SkyVariant(kind: .clear, timeOfDay: .dawn))
        collected.insert(SkyVariant(kind: .clear, timeOfDay: .dusk))
        #expect(SkyVariant.zukanCollectedCount(in: collected) == 16)
    }

    /// 日の出・日の入りの前後1時間はマジックアワーとして扱う。
    @Test("時間帯の判定")
    func timeOfDayClassification() {
        let sunrise = Date(timeIntervalSince1970: 1_800_000_000)
        let sunset = sunrise.addingTimeInterval(12 * 3600)

        // 日の出30分後 → 朝焼け
        #expect(TimeOfDay.at(sunrise.addingTimeInterval(1800), sunrise: sunrise, sunset: sunset, isDay: true) == .dawn)
        // 日の入り30分前 → 夕暮れ
        #expect(TimeOfDay.at(sunset.addingTimeInterval(-1800), sunrise: sunrise, sunset: sunset, isDay: true) == .dusk)
        // 真昼 → 昼
        #expect(TimeOfDay.at(sunrise.addingTimeInterval(6 * 3600), sunrise: sunrise, sunset: sunset, isDay: true) == .day)
        // 真夜中 → 夜
        #expect(TimeOfDay.at(sunset.addingTimeInterval(4 * 3600), sunrise: sunrise, sunset: sunset, isDay: false) == .night)
    }
}
