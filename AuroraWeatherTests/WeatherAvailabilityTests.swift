import Testing
import Foundation
@testable import AuroraWeather

/// JMAの補完取得に失敗したとき、欠測を降水なし・外干し日和と扱わない。
@MainActor
struct WeatherAvailabilityTests {

    @Test("時間別一覧の途中に欠けがあるときだけ不足を案内する")
    func internalHourlyGapsAreReported() {
        let start = Date(timeIntervalSince1970: 2_000_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let aligned = calendar.dateInterval(of: .hour, for: start)!.start
        func hour(_ id: Int, _ offset: TimeInterval) -> HourForecast {
            HourForecast(id: id, date: aligned.addingTimeInterval(offset), temperature: 20,
                         kind: .clear, isDay: true, precipitationProbability: 10)
        }
        let complete = (0..<24).map { hour($0, Double($0) * 3600) }
        #expect(!HourlyForecastCard.hasMissingHours([], now: start, calendar: calendar))
        #expect(!HourlyForecastCard.hasMissingHours(complete, now: start, calendar: calendar))
        #expect(HourlyForecastCard.hasMissingHours(Array(complete.dropFirst()), now: start, calendar: calendar))
        #expect(HourlyForecastCard.hasMissingHours(Array(complete.dropLast()), now: start, calendar: calendar))
        #expect(HourlyForecastCard.hasMissingHours(complete.enumerated().filter { $0.offset != 3 }.map(\.element), now: start, calendar: calendar))
    }

    @Test("夏時間切替日の通常の時間列は欠測と扱わない")
    func daylightSavingDoesNotInventMissingHours() throws {
        let parse = ISO8601DateFormatter()
        for (zone, value) in [("America/New_York", "2026-11-01T04:30:00Z"), ("Australia/Lord_Howe", "2026-10-03T14:30:00Z")] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zone))
            let now = try #require(parse.date(from: value))
            let start = try #require(calendar.dateInterval(of: .hour, for: now)?.start)
            let hours = (0..<24).map { index in
                HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600), temperature: 20,
                             kind: .clear, isDay: true, precipitationProbability: 10)
            }
            #expect(!HourlyForecastCard.hasMissingHours(hours, now: now, calendar: calendar), "\(zone)")
            #expect(HourlyForecastCard.hasMissingHours(hours.enumerated().filter { $0.offset != 3 }.map(\.element), now: now, calendar: calendar), "\(zone)")
            #expect(HourlyForecastCard.hasMissingHours(Array(hours.dropFirst()), now: now, calendar: calendar), "\(zone): first")
            #expect(HourlyForecastCard.hasMissingHours(Array(hours.dropLast()), now: now, calendar: calendar), "\(zone): last")
            // A half-hour offset can place the provider's hourly grid between
            // local clock-hour boundaries after a daylight-saving transition.
            let shifted = hours.map { hour in
                HourForecast(id: hour.id, date: hour.date.addingTimeInterval(1800), temperature: hour.temperature,
                             kind: hour.kind, isDay: hour.isDay, precipitationProbability: hour.precipitationProbability)
            }
            #expect(!HourlyForecastCard.hasMissingHours(shifted, now: now, calendar: calendar), "\(zone): shifted")
            #expect(HourlyForecastCard.hasMissingHours(Array(shifted.dropFirst()), now: now, calendar: calendar), "\(zone): shifted first")
            #expect(HourlyForecastCard.hasMissingHours(Array(shifted.dropLast()), now: now, calendar: calendar), "\(zone): shifted last")
        }
    }

    @Test("時間が進むと欠測のない次の24時間へ切り替わり、末尾の欠測を示す")
    func hourlyCoverageMovesWithCurrentTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = Date(timeIntervalSince1970: 2_000_000)
        let start = calendar.dateInterval(of: .hour, for: date)!.start
        let hours = (0...24).map { index in
            HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600), temperature: 20,
                         kind: .clear, isDay: true, precipitationProbability: 10)
        }
        let current = HourlyForecastCard.columnsForDisplay(hours, now: start.addingTimeInterval(60), calendar: calendar)
        let later = HourlyForecastCard.columnsForDisplay(hours, now: start.addingTimeInterval(3660), calendar: calendar)
        #expect(current.count == 24 && later.count == 24)
        #expect(!HourlyForecastCard.hasMissingHours(current, now: start.addingTimeInterval(60), calendar: calendar))
        #expect(!HourlyForecastCard.hasMissingHours(later, now: start.addingTimeInterval(3660), calendar: calendar))
        let incomplete = HourlyForecastCard.columnsForDisplay(Array(hours.dropLast()), now: start.addingTimeInterval(3660), calendar: calendar)
        #expect(HourlyForecastCard.hasMissingHours(incomplete, now: start.addingTimeInterval(3660), calendar: calendar))
    }

    @Test("旧形式の時間別予報は読み込めるが昼夜不明として扱い、降水確率は保持する")
    func legacyHourlyCacheIsReadableWithoutInventingDaylight() throws {
        let date = Date(timeIntervalSince1970: 2_000_000)
        let original = HourForecast(id: 1, date: date, temperature: 17, kind: .clear, isDay: false, precipitationProbability: 80)
        let data = try JSONEncoder().encode(original)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "daylightKnown")
        let legacy = try JSONDecoder().decode(HourForecast.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(!legacy.hasKnownDaylight)
        #expect(legacy.precipitationProbability == 80)
        let newUnknown = HourForecast(id: 2, date: date, temperature: 17, kind: .clear, isDay: false, precipitationProbability: 80, daylightKnown: false)
        let decoded = try JSONDecoder().decode(HourForecast.self, from: JSONEncoder().encode(newUnknown))
        #expect(!decoded.hasKnownDaylight && decoded.precipitationProbability == 80)
        let notification = HourForecast(id: 3, date: date.addingTimeInterval(7200), temperature: 17,
                                        kind: .clear, isDay: false, precipitationProbability: 80, daylightKnown: false)
        #expect(NotificationService.rainCandidate(hours: [notification], now: date)?.probability == 80)
        struct OlderHour: Decodable {
            let id: Int
            let date: Date
            let isDay: Bool
            let precipitationProbability: Double?
        }
        let oldReader = try JSONDecoder().decode(OlderHour.self, from: JSONEncoder().encode(newUnknown))
        #expect(oldReader.id == 2 && oldReader.precipitationProbability == 80)
    }

    @Test("同じ予報時刻に複数の降水確率があれば先頭を採用しない")
    func duplicateHourlyProbabilitiesAreUnavailable() {
        let start = Date(timeIntervalSince1970: 2_000_000)
        func forecast(_ id: Int, _ offset: TimeInterval, _ value: Double?) -> HourForecast {
            HourForecast(id: id, date: start.addingTimeInterval(offset), temperature: 20,
                         kind: .cloudy, isDay: true, precipitationProbability: value)
        }
        let first = forecast(0, 3600, 0)
        let conflicting = forecast(1, 3600, 100)
        let missing = forecast(2, 3600, nil)
        let following = forecast(3, 7200, 30)
        #expect(PrecipitationProbability.starting(at: start, in: [first, following]) == 0)
        #expect(PrecipitationProbability.starting(at: start, in: [first, conflicting, following]) == nil)
        #expect(PrecipitationProbability.starting(at: start, in: [conflicting, first, following]) == nil)
        #expect(PrecipitationProbability.starting(at: start, in: [first, missing, following]) == nil)
        #expect(PrecipitationProbability.starting(at: start.addingTimeInterval(3600), in: [first, conflicting, following]) == 30)
        #expect(PrecipitationProbability.completeMaximum(hours: [first, conflicting, following], from: start, until: start.addingTimeInterval(7200)) == nil)
        func weather(_ hours: [HourForecast]) -> WeatherBundle {
            WeatherBundle(fetchedAt: start, timeZoneID: "UTC", temperature: 20, apparentTemperature: 20,
                          kind: .clear, isDay: true, humidity: 50, windSpeed: 3, windDirection: 0,
                          pressure: 1013, uvIndex: nil, visibility: nil, sunrise: start, sunset: start,
                          hours: hours, days: [])
        }
        #expect(weather([first, conflicting]).maxPrecipitationProbability(withinHours: 2, now: start) == nil)
        #expect(weather([conflicting, missing, following]).maxPrecipitationProbability(withinHours: 2, now: start) == 30)
        #expect(weather([following, missing, conflicting]).maxPrecipitationProbability(withinHours: 2, now: start) == 30)
    }

    @Test("日の出入りは地点の日付が違うとき日付を伴い、今日の状態と区別する")
    func sunEventsUsePlaceDay() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let parse = ISO8601DateFormatter()
        let rise = try #require(parse.date(from: "2026-11-09T21:20:00Z"))
        let set = try #require(parse.date(from: "2026-11-10T07:41:00Z"))
        let sameDay = try #require(parse.date(from: "2026-11-10T14:30:00Z"))
        let nextDay = try #require(parse.date(from: "2026-11-10T15:30:00Z"))
        #expect(SunArcView.eventsAreToday(sunrise: rise, sunset: set, now: sameDay, timeZone: zone))
        #expect(!SunArcView.eventsAreToday(sunrise: rise, sunset: set, now: nextDay, timeZone: zone))
        #expect(!SunArcView.eventsAreToday(sunrise: rise, sunset: set.addingTimeInterval(86_400), now: sameDay, timeZone: zone))
        #expect(SunArcView.canShowDaylightProgress(sunrise: rise, sunset: set, now: sameDay, timeZone: zone))
        #expect(!SunArcView.canShowDaylightProgress(sunrise: set, sunset: rise, now: sameDay, timeZone: zone))
        #expect(!SunArcView.canShowDaylightProgress(sunrise: rise, sunset: rise, now: sameDay, timeZone: zone))
        #expect(!SunArcView.canShowDaylightProgress(sunrise: rise, sunset: set, now: nextDay, timeZone: zone))
        let label = SunArcView.accessibilityText(sunrise: rise, sunset: set, now: nextDay, timeZone: zone, locale: Locale(identifier: "ja_JP"))
        #expect(label.contains("2026"))
        #expect(label.contains("6:20") && label.contains("16:41"))
    }

    @Test("報告された晴れと雨の予報を混同せず、確率の時間帯を合わせる")
    func reportedClearWeatherUsesFollowingHourProbability() throws {
        let start = try #require(ISO8601DateFormatter().date(from: "2026-11-09T12:00:00Z"))
        let probabilities = [53.0, 40.0, 24.0, 14.0]
        let hours = probabilities.enumerated().map { index, probability in
            HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600),
                         temperature: 8, kind: .clear, isDay: false, precipitationProbability: probability)
        }
        #expect(hours[0].kind == .clear)
        #expect(PrecipitationProbability.starting(at: start, in: hours) == 40)
        #expect(PrecipitationProbability.starting(at: start.addingTimeInterval(3600), in: hours) == 24)
        #expect(PrecipitationProbability.starting(at: hours[3].date, in: hours) == nil)
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let label = HourlyForecastCard.accessibilityTimeLabel(isCurrentHour: true, date: start, timeZone: zone)
        #expect(label.contains(start.hourLabel(in: zone)))
        #expect(HourlyForecastCard.forecastExplanation == String(localized: "気温・天気は各時刻、降水確率はその時刻から1時間の予報です。「今」は現在の時間帯を示します。"))
    }

    @Test("空玉の説明は予報の記録であることと記録時間帯を伝え、保存値を変えない")
    func forecastOrbExplanationDoesNotChangeSavedRecord() throws {
        let orb = DailyOrb(dateKey: "2026-11-09", kind: .drizzle, tempMax: 13, tempMin: 4,
                           humidity: 70, precipProbability: 73, placeName: "Synthetic QA", timeOfDay: .night)
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let before = try encoder.encode(orb)
        #expect(TodayOrbCard.forecastExplanation == String(localized: "予報の記録です。今の天気と異なることがあります。"))
        let period = TimeOfDay.night.label
        #expect(TodayOrbCard.recordedTimeLabel(.night) == String(localized: "記録時の時間帯：\(period)"))
        #expect(try encoder.encode(orb) == before)
        #expect(try JSONDecoder().decode(DailyOrb.self, from: before) == orb)
    }

    @Test("傘と洗濯の案内は対象期間と計算根拠を示す")
    func adviceExplainsTimeframeWithoutPromisingRain() {
        #expect(UmbrellaForecast.hours == 10)
        #expect(LaundryIndexView.forecastHours == 14)
        #expect(UmbrellaIndexView.timeframeText == String(localized: "今後10時間の最大降水確率"))
        #expect(LaundryIndexView.calculationExplanation == String(localized: "今後14時間の降水予報と取得した湿度・風から算出"))
        let advice = String(localized: "傘の携帯をおすすめ")
        #expect(UmbrellaIndexView(probability: 70).accessibilityText == String(localized: "今後10時間の最大降水確率\(70)パーセント、\(advice)"))
        #expect(!UmbrellaIndexView(probability: 70).accessibilityText.contains(String(localized: "傘が必須です")))
    }
    @Test("不正な風速や風向を正常な数値として表示しない")
    func invalidWindIsUnavailable() {
        for invalid in [Double.nan, .infinity, -.infinity, -1, 1e100] {
            for units in [UnitSystem.celsius, .fahrenheit] {
                #expect(WindCompassView.displayedSpeed(invalid, units: units) == nil)
                #expect(WindCompassView.accessibilityText(direction: 90, speed: invalid, units: units).contains(String(localized: "データなし")))
            }
        }
        #expect(WindCompassView.displayedSpeed(0, units: .celsius) == 0)
        #expect(WindCompassView.directionName(.nan) == String(localized: "データなし"))
    }
    @Test("風向は16方位の中心・境界・360度の折り返しで一致する")
    func windDirectionSixteenPointBoundaries() {
        let names = [
            String(localized: "北"), String(localized: "北北東"), String(localized: "北東"), String(localized: "東北東"),
            String(localized: "東"), String(localized: "東南東"), String(localized: "南東"), String(localized: "南南東"),
            String(localized: "南"), String(localized: "南南西"), String(localized: "南西"), String(localized: "西南西"),
            String(localized: "西"), String(localized: "西北西"), String(localized: "北西"), String(localized: "北北西")
        ]
        for index in names.indices {
            let center = Double(index) * 22.5
            #expect(WindCompassView.directionName(center) == names[index])
            #expect(WindCompassView.directionName(center + 11.249) == names[index])
            #expect(WindCompassView.directionName(center + 11.25) == names[(index + 1) % names.count])
            #expect(WindCompassView.directionName(center - 360) == names[index])
        }
        #expect(WindCompassView.directionName(.infinity) == String(localized: "データなし"))
    }
    @Test("気圧の説明は数値の高低に留め、境界を維持する")
    func pressureCommentDescribesPressureWithoutForecasting() {
        #expect(DetailsGrid.pressureComment(for: 1020) == String(localized: "気圧は高めです"))
        #expect(DetailsGrid.pressureComment(for: 1019) == String(localized: "標準的な気圧です"))
        #expect(DetailsGrid.pressureComment(for: 1005) == String(localized: "気圧は低めです"))
        #expect(DetailsGrid.pressureComment(for: 1006) == String(localized: "標準的な気圧です"))

    }

    @Test("気圧は正の有限値かつ表示可能な値だけを対象にする")
    func pressureMustBePositiveAndFinite() {
        for invalid in [0.0, -1.0, Double.nan, .infinity, -.infinity, 1e100] {
            #expect(!DetailsGrid.isValidPressure(invalid))
        }
        for valid in [950.0, 1013.0, 1050.0] {
            #expect(DetailsGrid.isValidPressure(valid))
        }
    }

    @Test("湿度が欠測でも有効な視程は読み上げに含める")
    func visibilityRemainsAccessibleWhenHumidityIsInvalid() {
        for units in [UnitSystem.celsius, .fahrenheit] {
            let missing = HumidityView(value: -1, visibility: nil, units: units).accessibilityText
            let valid = HumidityView(value: -1, visibility: 1000, units: units).accessibilityText
            let invalid = HumidityView(value: -1, visibility: -1, units: units).accessibilityText
            #expect(missing.contains(String(localized: "データなし")))
            #expect(valid.hasPrefix(missing))
            #expect(valid != missing)
            #expect(invalid == missing)
        }
    }

    @Test("不正な視程は湿度の読み上げに含めず、ゼロを含む有効値は維持する")
    func invalidVisibilityDoesNotAppear() {
        for units in [UnitSystem.celsius, .fahrenheit] {
            let missing = HumidityView(value: 50, visibility: nil, units: units).accessibilityText
            for invalid in [-1.0, Double.nan, .infinity, -.infinity] {
                #expect(HumidityView(value: 50, visibility: invalid, units: units).accessibilityText == missing)
            }
            for valid in [0.0, 1000.0] {
                #expect(HumidityView(value: 50, visibility: valid, units: units).accessibilityText != missing)
            }
        }
    }

    @Test("不正な湿度は欠測として表示し、洗濯指数を計算しない")
    func invalidHumidityIsUnavailable() {
        for invalid in [Double.nan, .infinity, -.infinity, -1, 101, 1e100] {
            #expect(HumidityView.validValue(invalid) == nil)
            #expect(HumidityView.valueText(invalid) == "—")
            #expect(HumidityView(value: invalid).accessibilityText.contains(String(localized: "データなし")))
            #expect(LaundryIndexView.score(humidity: invalid, windSpeed: 3, precipProbability: 20) == nil)
        }
        #expect(HumidityView.valueText(0) == "0%")
        #expect(HumidityView.valueText(100) == "100%")
        #expect(LaundryIndexView.score(humidity: 50, windSpeed: .nan, precipProbability: 20) == nil)
        #expect(LaundryIndexView.score(humidity: 50, windSpeed: 3, precipProbability: .infinity) == nil)
    }
    @Test("湿度の説明は表示した値に沿い、体感を断定しない")
    func humidityDescriptionMatchesDisplayedValue() {
        #expect(HumidityView.description(for: 74.5) == String(localized: "湿度が高めです"))
        #expect(HumidityView.description(for: 74.4) == nil)
        #expect(HumidityView.description(for: 35.4) == String(localized: "湿度が低めです"))
        #expect(HumidityView.description(for: 35.5) == nil)
        #expect(HumidityView.description(for: .nan) == String(localized: "データなし"))
        let high = HumidityView(value: 74.5, visibility: 1000).accessibilityText
        #expect(high.contains(String(localized: "湿度が高めです")))
        #expect(high.contains("1")) // valid visibility is still announced
        #expect(HumidityView(value: 35.4).accessibilityText.contains(String(localized: "湿度が低めです")))
        #expect(!HumidityView(value: 50).accessibilityText.contains(String(localized: "湿度が高めです")))
    }
    @Test("異常なUV指数は欠測として表示・読み上げする")
    func invalidUVIsUnavailable() {
        for invalid in [Double.nan, .infinity, -.infinity, -1, 1e100] {
            #expect(UVGaugeView.validValue(invalid) == nil)
            #expect(UVGaugeView.accessibilityText(value: invalid) == UVGaugeView.accessibilityText(value: nil))
        }
        #expect(UVGaugeView.validValue(0) == 0)
        #expect(UVGaugeView.validValue(5.5) == 5.5)
        #expect(UVGaugeView.accessibilityText(value: 0).contains("0"))
    }
    @Test("UV指数の強さは表示した整数と一致する")
    func uvLevelMatchesDisplayedIntegerAtBoundaries() {
        let cases: [(Double, Double, String, String)] = [
            (2.49, 2.5, String(localized: "低い"), String(localized: "中程度")),
            (5.49, 5.5, String(localized: "中程度"), String(localized: "強い")),
            (7.49, 7.5, String(localized: "強い"), String(localized: "非常に強い")),
            (10.49, 10.5, String(localized: "非常に強い"), String(localized: "極端に強い"))
        ]
        for (below, above, lowerLevel, upperLevel) in cases {
            #expect(UVGaugeView.level(for: below).0 == lowerLevel)
            #expect(UVGaugeView.level(for: above).0 == upperLevel)
            #expect(UVGaugeView.accessibilityText(value: above).contains(upperLevel))
        }
    }
    @Test("時間別表示は次の時刻の確率を使い、間が欠けたら補わない")
    func hourlyProbabilityUsesFollowingTimestamp() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func forecast(_ index: Int, _ probability: Double?) -> HourForecast {
            HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600), temperature: 20, kind: .clear, isDay: true, precipitationProbability: probability)
        }
        let hours = [forecast(0, 90), forecast(1, 20), forecast(3, 70), forecast(4, nil), forecast(5, 101), forecast(6, 0), forecast(7, 19)]
        #expect(PrecipitationProbability.starting(at: start, in: hours) == 20)
        #expect(PrecipitationProbability.starting(at: start.addingTimeInterval(3600), in: hours) == nil)
        #expect(PrecipitationProbability.starting(at: start.addingTimeInterval(7200), in: hours) == 70)
        #expect(PrecipitationProbability.starting(at: start.addingTimeInterval(10800), in: hours) == nil)
        #expect(PrecipitationProbability.starting(at: start.addingTimeInterval(14400), in: hours) == nil)
        #expect(PrecipitationProbability.starting(at: start.addingTimeInterval(18000), in: hours) == 0)
        #expect(PrecipitationProbability.starting(at: start.addingTimeInterval(21600), in: hours) == 19)
    }

    @Test("24時間分の最後の列は次時刻を参照し、欠測だけを案内する")
    func hourlyColumnsReserveLastForecastForProbability() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let hourStart = calendar.dateInterval(of: .hour, for: start)!.start
        let hours = (0...24).map { index in
            HourForecast(id: index, date: hourStart.addingTimeInterval(Double(index) * 3600), temperature: 20, kind: .clear, isDay: true, precipitationProbability: 20)
        }
        for minutes in [10.0, 50.0] {
            let now = hourStart.addingTimeInterval(minutes * 60)
            let columns = HourlyForecastCard.columnsForDisplay(hours, now: now, calendar: calendar)
            #expect(columns.count == 24)
            #expect(columns.last?.id == 23)
            #expect(columns.allSatisfy { PrecipitationProbability.starting(at: $0.date, in: hours) == 20 })
            let missing = Array(hours.dropLast())
            #expect(PrecipitationProbability.starting(at: columns[23].date, in: missing) == nil)
        }
    }
    @Test("時間別の降水確率は欠測と低い数値を区別する")
    func hourlyProbabilityDistinguishesMissingFromKnownValues() {
        #expect(HourlyForecastCard.precipitationText(nil) == "—")
        #expect(HourlyForecastCard.precipitationText(0) == "0%")
        #expect(HourlyForecastCard.precipitationText(19) == "19%")
        #expect(HourlyForecastCard.precipitationText(20) == "20%")
        #expect(HourlyForecastCard.precipitationText(100) == "100%")
        #expect(HourlyForecastCard.precipitationText(19.5) == "20%")
        #expect(PrecipitationProbability.displayedInteger(19.49) == 19)
        #expect(PrecipitationProbability.displayedInteger(19.5) == 20)
        #expect(PrecipitationProbability.displayedInteger(nil) == nil)
        #expect(PrecipitationProbability.displayedInteger(101) == nil)
        let base = "QA"
        #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: nil) == String(localized: "\(base)、表示時刻から1時間の降水確率は情報なし"))
        #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: 0) == String(localized: "\(base)、表示時刻から1時間の降水確率\(0)パーセント"))
        #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: 19) == String(localized: "\(base)、表示時刻から1時間の降水確率\(19)パーセント"))
        #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: 20) == String(localized: "\(base)、表示時刻から1時間の降水確率\(20)パーセント"))
        #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: 19.5) == String(localized: "\(base)、表示時刻から1時間の降水確率\(20)パーセント"))
    }

    @Test("日別予報は一日の最大降水確率を読み上げ、欠測を区別する")
    func dailyProbabilityUsesDailyMeaning() {
        let base = "QA"
        #expect(DailyForecastCard.precipitationAccessibilityText(base: base, probability: nil) == String(localized: "\(base)、一日の最大降水確率は情報なし"))
        #expect(DailyForecastCard.precipitationAccessibilityText(base: base, probability: 19.5) == String(localized: "\(base)、一日の最大降水確率\(20)パーセント"))
        #expect(DailyForecastCard.precipitationAccessibilityText(base: base, probability: -1) == String(localized: "\(base)、一日の最大降水確率は情報なし"))
    }
    @Test("不正な降水確率は情報なしとして表示し読み上げる")
    func invalidProbabilityIsUnavailable() {
        let base = "QA"
        for value in [-1.0, 101.0, Double.nan, Double.infinity, -Double.infinity] {
            #expect(HourlyForecastCard.validPrecipitationProbability(value) == nil)
            #expect(HourlyForecastCard.precipitationText(value) == "—")
            #expect(HourlyForecastCard.precipitationAccessibilityText(base: base, probability: value) == String(localized: "\(base)、表示時刻から1時間の降水確率は情報なし"))
        }
        #expect(HourlyForecastCard.validPrecipitationProbability(0) == 0)
        #expect(HourlyForecastCard.validPrecipitationProbability(100) == 100)
    }
    @Test("降水確率の欠測は0%と表示・読み上げしない")
    func missingUmbrellaProbability() {
        let view = UmbrellaIndexView(probability: nil)

        #expect(view.valueText == "—")
        #expect(view.accessibilityText == String(localized: "傘指数、情報なし。時間別予報が不足しています"))
        #expect(!view.accessibilityText.contains { $0.isNumber })
    }

    @Test("雨・霧雨・雪・雷雨の予報と、この先の最大降水確率を区別する")
    func wetConditionIsNotDismissedByLowProbability() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for kind in [WeatherKind.rain, .drizzle, .snow, .thunderstorm] {
            for probability: Double? in [0, 10, 75, nil] {
                let hours = (1...10).map { index in
                    HourForecast(id: index, date: start.addingTimeInterval(Double(index) * 3600),
                                 temperature: 3, kind: .clear, isDay: true,
                                 precipitationProbability: index == 4 ? probability : 0)
                }
                let weather = WeatherBundle(fetchedAt: start, timeZoneID: "UTC", temperature: 3,
                    apparentTemperature: 2, kind: kind, isDay: true, humidity: 80, windSpeed: 3,
                    windDirection: 0, pressure: 1000, uvIndex: nil, visibility: nil, sunrise: start,
                    sunset: start.addingTimeInterval(36000), hours: hours, days: [])
                let rain = UmbrellaForecast(weather: weather, now: start)
                let summary = QuickRainSummary(weather: weather, forecast: rain).message(locale: .current)
                #expect(summary.headline.contains(kind.label))
                #expect(summary.label.contains(kind.label))
                #expect(!summary.label.contains(String(localized: "不要でしょう")))
                #expect(rain.index.accessibilityText.contains(kind.label))
                #expect(!rain.index.accessibilityText.contains(String(localized: "不要でしょう")))
                if let probability {
                    #expect(summary.chance.contains(String(Int(probability))))
                    #expect(rain.index.valueText == String(Int(probability)))
                    if probability > 0 {
                        #expect(summary.note.map { !$0.isEmpty && summary.label.hasPrefix($0) } == true)
                        #expect(rain.peak?.firstInterval.start == start.addingTimeInterval(3 * 3600))
                    }
                } else {
                    #expect(rain.index.valueText == "—")
                    #expect(summary.chance == String(localized: "今後10時間の最大降水確率は不明"))
                }
            }
        }
    }

    @Test("実際に0%の予報は欠測と区別して表示する")
    func knownZeroUmbrellaProbability() {
        let view = UmbrellaIndexView(probability: 0)

        #expect(view.valueText == "0")
        #expect(view.accessibilityText.contains("0"))
        #expect(view.accessibilityText.contains(String(localized: "不要でしょう")))
        #expect(!view.accessibilityText.contains(String(localized: "情報なし")))
    }

    @Test("傘の案内は表示した降水確率の境界に一致し、不正値を欠測とする")
    func umbrellaAdviceMatchesDisplayedProbability() {
        let cases: [(Double, String, String)] = [
            (19.4, "19", String(localized: "不要でしょう")),
            (19.5, "20", String(localized: "念のため持って")),
            (49.4, "49", String(localized: "念のため持って")),
            (49.5, "50", String(localized: "傘の携帯をおすすめ"))
        ]
        for (probability, displayed, advice) in cases {
            let view = UmbrellaIndexView(probability: probability)
            #expect(view.valueText == displayed)
            #expect(view.accessibilityText.contains(advice))
        }
        for invalid in [Double.nan, .infinity, -1, 101] {
            let view = UmbrellaIndexView(probability: invalid)
            #expect(view.valueText == "—")
            #expect(view.accessibilityText == String(localized: "傘指数、情報なし。時間別予報が不足しています"))
        }
    }

    @Test("降水確率が欠けている洗濯指数は採点・外干し推奨をしない")
    func missingLaundryProbability() {
        let view = LaundryIndexView(humidity: 50, windSpeed: 3, precipProbability: nil)

        #expect(LaundryIndexView.score(humidity: 50, windSpeed: 3, precipProbability: nil) == nil)
        #expect(view.valueText == "—")
        #expect(view.accessibilityText == String(localized: "洗濯指数、情報なし。時間別予報が不足しています"))
        #expect(!view.accessibilityText.contains { $0.isNumber })
    }

    @Test("降水確率がある洗濯指数は既存の採点と上下限を維持する")
    func knownLaundryProbabilityKeepsExistingScores() {
        #expect(LaundryIndexView.score(humidity: 50, windSpeed: 3, precipProbability: 0) == 100)
        #expect(LaundryIndexView.score(humidity: 50, windSpeed: 3, precipProbability: 50) == 56)
        #expect(LaundryIndexView.score(humidity: 100, windSpeed: 0, precipProbability: 100) == 0)

        let view = LaundryIndexView(humidity: 50, windSpeed: 3, precipProbability: 0)
        #expect(view.valueText == "100")
        #expect(view.accessibilityText.contains(String(localized: "乾きやすそう")))
        #expect(!view.accessibilityText.contains(String(localized: "情報なし")))
    }

    @Test("洗濯指数は各点数帯の案内を読み上げ用テキストに含める")
    func laundryAdviceMatchesEachScoreBand() {
        let cases: [(Double, Int, String)] = [
            (0, 100, String(localized: "乾きやすそう")),
            (25, 79, String(localized: "外干しできそう")),
            (50, 56, String(localized: "部屋干し推奨")),
            (75, 34, String(localized: "乾きにくそう")),
            (95, 16, String(localized: "外干しは控えて"))
        ]
        for (probability, score, advice) in cases {
            let view = LaundryIndexView(humidity: 50, windSpeed: 3, precipProbability: probability)
            #expect(view.valueText == String(score))
            #expect(view.accessibilityText.contains(advice))
        }
    }
    @Test("降水確率のピークは終了時刻の直前1時間。離れた同率の時間をつなげない")
    func peakUsesHourlyIntervalsAndClipsToWindow() throws {
        let base = Date(timeIntervalSinceReferenceDate: 0)
        func hour(_ index: Int, _ value: Double?) -> HourForecast {
            HourForecast(id: index, date: base.addingTimeInterval(Double(index) * 3600),
                         temperature: 20, kind: .clear, isDay: true, precipitationProbability: value)
        }
        let start = base.addingTimeInterval(900)
        let end = start.addingTimeInterval(10 * 3600)
        var hours = (1...11).map { hour($0, [1, 2, 11].contains($0) ? 60 : 10) }
        let first = try #require(PrecipitationProbability.peak(hours: hours.reversed(), from: start, until: end))
        #expect(first.probability == 60)
        #expect(first.firstInterval == DateInterval(start: start, end: hours[1].date))
        #expect(first.occursAgain)
        hours[10] = hour(11, 90)
        let last = try #require(PrecipitationProbability.peak(hours: hours, from: start, until: end))
        #expect(last.firstInterval == DateInterval(start: hours[9].date, end: end))
        #expect(!last.occursAgain)
        #expect(PrecipitationProbability.peak(hours: hours + [hours[2]], from: start, until: end) == nil)
        hours[4] = hour(5, nil)
        #expect(PrecipitationProbability.peak(hours: hours, from: start, until: end) == nil)
    }

    @Test("降水ピークの時刻は地点の日付に合わせ、一定の確率にピークを作らない")
    func peakLabelUsesForecastDayAndHandlesFlatProbability() throws {
        let start = try #require(ISO8601DateFormatter().date(from: "2026-11-19T13:00:00Z"))
        let window = DateInterval(start: start, duration: 10 * 3600)
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let locale = Locale(identifier: "ja_JP")
        func label(_ probability: Double, _ interval: DateInterval, zone: TimeZone = tokyo) -> String? {
            QuickRainSummary.timing(for: .init(probability: probability, firstInterval: interval, occursAgain: false),
                                        window: window, timeZone: zone, locale: locale)?.description
        }
        let crossing = DateInterval(start: start.addingTimeInterval(3600), duration: 2 * 3600)
        let local = try #require(label(60, crossing))
        #expect(local.contains("23:00"))
        #expect(local.contains("1:00"))
        let utc = try #require(label(60, crossing, zone: TimeZone(secondsFromGMT: 0)!))
        #expect(utc.contains("14:00") && utc.contains("16:00"))
        let tomorrow = try #require(label(60, DateInterval(start: crossing.end, duration: 3600)))
        let clock = "1:00"
        let dayMarker = String(localized: "明日 \(clock)", locale: locale)
        #expect(local.contains(dayMarker))
        #expect(tomorrow.contains(dayMarker))
        #expect(label(0, window) == nil)
        #expect(label(35, window) == String(localized: "10時間を通して同じ確率", locale: locale))
    }

    @Test("夏時間終了で1時が続く場合は地点のUTCオフセットで区別する")
    func repeatedClockHoursInPeakLabel() throws {
        let start = try #require(ISO8601DateFormatter().date(from: "2026-11-01T04:00:00Z"))
        let window = DateInterval(start: start, duration: 10 * 3600)
        let interval = DateInterval(start: start.addingTimeInterval(3600), duration: 3600)
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let peak = PrecipitationProbability.Peak(probability: 70, firstInterval: interval, occursAgain: false)
        let label = try #require(QuickRainSummary.timing(for: peak, window: window, timeZone: zone,
                                                             locale: Locale(identifier: "en_US"))?.description)
        #expect(label.contains("04:00") && label.contains("05:00"))
    }

    @Test("傘の案内は日本語の同日・整時だけを18〜20時と短くする")
    func umbrellaClocksShortenOnlyUnambiguousJapaneseHours() throws {
        let start = try #require(ISO8601DateFormatter().date(from: "2026-12-12T02:00:00Z")) // 東京11時
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let window = DateInterval(start: start, duration: 10 * 3600)
        let evening = start.addingTimeInterval(7 * 3600)
        func clocks(_ interval: DateInterval, window: DateInterval, locale: String = "ja_JP") throws
            -> (start: String, end: String) {
            let peak = PrecipitationProbability.Peak(probability: 70, firstInterval: interval, occursAgain: false)
            return try #require(QuickRainSummary.timing(for: peak, window: window, timeZone: zone,
                                                       locale: Locale(identifier: locale))?.clocks)
        }
        let wholeHours = DateInterval(start: evening, duration: 2 * 3600)
        let compact = try clocks(wholeHours, window: window)
        #expect(compact.start == "18" && compact.end == "20時")
        let partial = try clocks(DateInterval(start: evening.addingTimeInterval(1800), end: wholeHours.end), window: window)
        #expect(partial.start == "18:30" && partial.end == "20:00")
        let overnightWindow = DateInterval(start: evening, duration: 10 * 3600)
        let acrossMidnight = try clocks(DateInterval(start: evening.addingTimeInterval(5 * 3600), duration: 2 * 3600),
                                        window: overnightWindow)
        #expect(acrossMidnight.start == "23:00")
        #expect(acrossMidnight.end == String(localized: "明日 \("1:00")", locale: Locale(identifier: "ja_JP")))
        for locale in ["en_US", "ja_JP@hours=h12"] {
            let full = try clocks(wholeHours, window: window, locale: locale)
            #expect(full.start.contains("6:00") && full.end.contains("8:00"))
        }
    }

    @Test("傘と洗濯の判断は対象時間の予報がそろう場合だけ行う")
    func adviceRequiresCompleteHourlyCoverage() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func forecasts(_ values: [Double?]) -> [HourForecast] {
            values.enumerated().map { index, probability in
                HourForecast(id: index, date: now.addingTimeInterval(Double(index + 1) * 3600), temperature: 20,
                             kind: .clear, isDay: true, precipitationProbability: probability)
            }
        }
        var values = Array<Double?>(repeating: 0, count: 14)
        values[9] = 80
        values[13] = 90
        #expect(DetailsGrid.adviceProbability(hours: forecasts(values), limit: 10, now: now) == 80)
        #expect(DetailsGrid.adviceProbability(hours: forecasts(values), limit: 14, now: now) == 90)
        values[5] = nil
        #expect(DetailsGrid.adviceProbability(hours: forecasts(values), limit: 10, now: now) == nil)
        #expect(DetailsGrid.adviceProbability(hours: forecasts(Array(values.prefix(9))), limit: 10, now: now) == nil)
        values[5] = 0
        values[5] = 101
        #expect(DetailsGrid.adviceProbability(hours: forecasts(values), limit: 10, now: now) == nil)
        values[5] = 0
        var gap = forecasts(values)
        gap.remove(at: 5)
        #expect(DetailsGrid.adviceProbability(hours: gap, limit: 10, now: now) == nil)
        #expect(DetailsGrid.adviceProbability(hours: Array(forecasts(values).dropFirst(2)), limit: 10, now: now) == nil)
        #expect(DetailsGrid.adviceProbability(hours: forecasts(values), limit: 0, now: now) == nil)
        #expect(DetailsGrid.adviceProbability(hours: forecasts(Array(repeating: 0, count: 10)), limit: 10, now: now) == 0)
        let halfHour = now.addingTimeInterval(1800)
        #expect(DetailsGrid.adviceProbability(hours: forecasts(Array(repeating: 0, count: 10)), limit: 10, now: halfHour) == nil)
        #expect(DetailsGrid.adviceProbability(hours: forecasts(Array(repeating: 0, count: 11)), limit: 10, now: halfHour) == 0)
    }

}

/// 日別予報がないときに、現在気温を今日の最高・最低として案内しない。
@MainActor
struct CurrentHeaderAvailabilityTests {
    /// 東京では11月6日0:30、ニューヨークでは11月5日10:30。
    private static let now = Date(timeIntervalSince1970: 1_793_892_600)

    @Test("逆転・非有限の日別気温は表示せず、後の日と保存値を保つ")
    func invalidExtremaAreNotDisplayed() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let tomorrow = try Self.day(7, in: zone, high: 18, low: 8)
        for (high, low) in [(3.0, 9.0), (Double.nan, 1.0), (10.0, Double.infinity), (1e100, 0.0)] {
            let invalid = try Self.day(6, in: zone, high: high, low: low)
            let weather = Self.bundle(timeZone: zone, days: [invalid, tomorrow])
            #expect(weather.dayForecast(for: Self.now) == nil)
            #expect(weather.upcomingDays(from: Self.now).map(\.id) == [tomorrow.id])
            #expect(weather.days.count == 2 && weather.days.first?.id == invalid.id)
            let summary = CurrentHeaderView.temperatureSummary(placeName: "Header QA", weather: weather, degrees: Self.celsius, now: Self.now)
            #expect(!summary.hasDailyForecast && summary.high == "—" && summary.low == "—")
        }
    }

    @Test("旧形式の気温逆転データは表示から除いても保存内容を保持する")
    func invertedCachedForecastRoundTripsUnchanged() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let invalid = try Self.day(6, in: zone, high: 3, low: 9)
        let tomorrow = try Self.day(7, in: zone, high: 18, low: 8)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let original = try encoder.encode(Self.bundle(timeZone: zone, days: [invalid, tomorrow]))
        let decoded = try JSONDecoder().decode(WeatherBundle.self, from: original)
        #expect(decoded.dayForecast(for: Self.now) == nil)
        #expect(decoded.upcomingDays(from: Self.now).map(\.id) == [tomorrow.id])
        #expect(decoded.days[0].tempMax == 3 && decoded.days[0].tempMin == 9)
        #expect(try encoder.encode(decoded) == original)
    }

    @Test("今日が欠測なら空配列・昨日だけ・明日だけでも最高最低を補わない")
    func missingTodayDoesNotUseCurrentOrOtherDays() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let yesterday = try Self.day(5, in: zone, high: 24, low: 14)
        let tomorrow = try Self.day(7, in: zone, high: 18, low: 8)
        let placeName = "Header QA"
        for days in [[], [yesterday], [tomorrow], [yesterday, tomorrow]] {
            let weather = Self.bundle(timeZone: zone, days: days)
            let summary = CurrentHeaderView.temperatureSummary(
                placeName: placeName, weather: weather, degrees: Self.celsius, now: Self.now
            )
            #expect(!summary.hasDailyForecast)
            #expect(summary.high == "—")
            #expect(summary.low == "—")
            #expect(summary.accessibilityLabel == String(localized: "\(placeName)、\(weather.kind.label)、現在\(Self.celsius(weather.temperature))、今日の最高・最低気温は情報なし"))
        }
    }

    @Test("今日の最高最低がある場合は0度や氷点下も欠測と区別して読み上げる")
    func knownExtremaKeepValuesAndAccessibility() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let placeName = "Header QA"
        let cases: [(high: Double, low: Double, highText: String, lowText: String)] = [
            (25, 11, "25°", "11°"),
            (0, -8, "0°", "-8°"),
            (-1, -12, "-1°", "-12°"),
            (0, 0, "0°", "0°")
        ]
        for item in cases {
            let days = try [
                Self.day(5, in: zone, high: 24, low: 14),
                Self.day(6, in: zone, high: item.high, low: item.low),
                Self.day(7, in: zone, high: 18, low: 8)
            ]
            let weather = Self.bundle(timeZone: zone, days: days)
            let summary = CurrentHeaderView.temperatureSummary(
                placeName: placeName, weather: weather, degrees: Self.celsius, now: Self.now
            )
            #expect(summary.hasDailyForecast)
            #expect(summary.high == item.highText)
            #expect(summary.low == item.lowText)
            #expect(summary.accessibilityLabel == String(localized: "\(placeName)、\(weather.kind.label)、現在\(Self.celsius(weather.temperature))、最高\(item.highText)、最低\(item.lowText)"))
        }
    }

    @Test("華氏では既知の最高最低を変換し欠測はダッシュのままにする")
    func fahrenheitFormatsKnownValuesOnly() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let placeName = "Header QA"
        let today = try Self.day(6, in: zone, high: 10, low: -10)
        let known = Self.bundle(timeZone: zone, days: [today])
        let summary = CurrentHeaderView.temperatureSummary(
            placeName: placeName, weather: known, degrees: Self.fahrenheit, now: Self.now
        )
        #expect(summary.hasDailyForecast)
        #expect(summary.high == "50°")
        #expect(summary.low == "14°")
        let current = "68°", high = "50°", low = "14°"
        #expect(summary.accessibilityLabel == String(localized: "\(placeName)、\(known.kind.label)、現在\(current)、最高\(high)、最低\(low)"))

        let savedSummary = CurrentHeaderView.temperatureSummary(
            placeName: placeName, weather: known, degrees: Self.fahrenheit, now: Self.now, isCached: true
        )
        #expect(savedSummary.accessibilityLabel == String(localized: "保存済みの天気、\(placeName)、\(known.kind.label)、\(current)、最高\(high)、最低\(low)"))

        let missing = Self.bundle(timeZone: zone, days: [])
        let missingSummary = CurrentHeaderView.temperatureSummary(
            placeName: placeName, weather: missing, degrees: Self.fahrenheit, now: Self.now
        )
        #expect(!missingSummary.hasDailyForecast)
        #expect(missingSummary.high == "—")
        #expect(missingSummary.low == "—")
        #expect(missingSummary.accessibilityLabel == String(localized: "\(placeName)、\(missing.kind.label)、現在\(current)、今日の最高・最低気温は情報なし"))
    }

    @Test("保存済みの日別予報も日付順で表示し、保存内容は変更しない")
    func cachedDailyForecastIsSortedForDisplay() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let today = try Self.day(6, in: zone, high: 20, low: 10)
        let tomorrow = try Self.day(7, in: zone, high: 21, low: 11)
        let next = try Self.day(8, in: zone, high: 22, low: 12)
        let weather = Self.bundle(timeZone: zone, days: [next, today, tomorrow])
        let restored = try JSONDecoder().decode(WeatherBundle.self, from: JSONEncoder().encode(weather))
        #expect(restored.upcomingDays(from: Self.now).map(\.date) == [today.date, tomorrow.date, next.date])
        #expect(restored.days.map(\.date) == [next.date, today.date, tomorrow.date])
    }

    @Test("10日間予報は地点の今日から10日で区切り、範囲外の日で欠測を埋めない")
    func dailyWindowExcludesLaterDaysAcrossDST() throws {
        let formatter = ISO8601DateFormatter()
        for (zoneID, instant) in [("America/New_York", "2026-10-30T16:00:00Z"), ("Australia/Lord_Howe", "2026-10-02T16:00:00Z"), ("Asia/Tokyo", "2026-11-05T16:00:00Z")] {
            let zone = try #require(TimeZone(identifier: zoneID))
            let now = try #require(formatter.date(from: instant))
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let start = calendar.startOfDay(for: now)
            let days = try (0...10).map { index in
                DayForecast(id: index, date: try #require(calendar.date(byAdding: .day, value: index, to: start)),
                            kind: .cloudy, tempMax: 20, tempMin: 10, precipitationProbability: 0)
            }
            let complete = Self.bundle(timeZone: zone, days: days.reversed())
            #expect(DailyForecastCard.forecastDays(weather: complete, now: now).map(\.id) == Array(0..<10))
            let missing = Self.bundle(timeZone: zone, days: days.filter { $0.id != 3 })
            #expect(DailyForecastCard.forecastDays(weather: missing, now: now).map(\.id) == [0, 1, 2, 4, 5, 6, 7, 8, 9])
            #expect(missing.days.count == 10)
        }
    }

    @Test("同じ瞬間でも都市の現地日付に合う最高最低を選ぶ")
    func forecastSelectionUsesCityLocalDay() throws {
        let cases = [
            (zone: "Asia/Tokyo", high: "8°", low: "-2°"),
            (zone: "America/New_York", high: "21°", low: "9°")
        ]
        for item in cases {
            let zone = try #require(TimeZone(identifier: item.zone))
            let days = try [
                Self.day(5, in: zone, high: 21, low: 9),
                Self.day(6, in: zone, high: 8, low: -2)
            ]
            let summary = CurrentHeaderView.temperatureSummary(
                placeName: "Header QA", weather: Self.bundle(timeZone: zone, days: days),
                degrees: Self.celsius, now: Self.now
            )
            #expect(summary.hasDailyForecast)
            #expect(summary.high == item.high)
            #expect(summary.low == item.low)
        }
    }

    private static func celsius(_ value: Double) -> String {
        "\(Int(UnitSystem.celsius.convert(value).rounded()))°"
    }

    private static func fahrenheit(_ value: Double) -> String {
        "\(Int(UnitSystem.fahrenheit.convert(value).rounded()))°"
    }

    private static func day(_ number: Int, in zone: TimeZone, high: Double, low: Double) throws -> DayForecast {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: number)))
        return DayForecast(id: number, date: date, kind: .cloudy, tempMax: high, tempMin: low, precipitationProbability: 0)
    }

    private static func bundle(timeZone: TimeZone, days: [DayForecast]) -> WeatherBundle {
        WeatherBundle(
            fetchedAt: now.addingTimeInterval(-3 * 3600), timeZoneID: timeZone.identifier,
            temperature: 20, apparentTemperature: 19, kind: .cloudy, isDay: false,
            humidity: 50, windSpeed: 3, windDirection: 180, pressure: 1013,
            uvIndex: nil, visibility: nil,
            sunrise: now.addingTimeInterval(6 * 3600), sunset: now.addingTimeInterval(17 * 3600),
            hours: [], days: days
        )
    }
}
