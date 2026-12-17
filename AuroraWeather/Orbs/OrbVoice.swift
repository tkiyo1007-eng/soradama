import Foundation

/// 「そらだまの一言」— 天気・気温・時間帯から、その日だけの短いセリフを選ぶ。
/// アプリに小さな人格を持たせるための、かわいさ担当のロジック。
enum OrbVoice {
    /// このあと雨が来るとみなす降水確率のしきい値
    private static let rainComingThreshold: Double = 60

    /// 表示中の最高気温どうしを引く。華氏の差に32を加えず、丸め方も表示に合わせる。
    static func highDifference(_ weather: WeatherBundle, now: Date, units: UnitSystem) -> Int? {
        guard let zone = TimeZone(identifier: weather.timeZoneID) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard calendar.isDate(weather.fetchedAt, inSameDayAs: now),
              let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)),
              let todayHigh = units.roundedTemperature(weather.dayForecast(for: now)?.tempMax),
              let previousHigh = units.roundedTemperature(weather.dayForecast(for: yesterday)?.tempMax)
        else { return nil }
        return Int(exactly: Double(todayHigh) - Double(previousHigh))
    }

    static func highComparison(_ difference: Int) -> String {
        if difference == 0 { return String(localized: "最高は昨日と同じ") }
        let amount = String(difference.magnitude)
        return difference > 0
            ? String(localized: "最高は昨日より\(amount)°高め")
            : String(localized: "最高は昨日より\(amount)°低め")
    }

    /// 雨の時間や傘の要否は直下の案内に任せ、服装を決める手がかりを一つだけ選ぶ。
    static func outingTip(for weather: WeatherBundle, rain: UmbrellaForecast) -> String? {
        let now = rain.window.start
        guard weather.canDisplay(at: now), now.timeIntervalSince(weather.fetchedAt) < 3600 else { return nil }
        if weather.kind == .snow { return String(localized: "足元は、滑りにくい靴で。") }
        if !weather.kind.isDry { return String(localized: "今日は濡れにくい靴で。") }
        guard let peak = rain.peak else { return nil }
        let feels = weather.apparentTemperature
        guard feels.isFinite else { return nil }
        if feels <= 5 { return String(localized: "外に出るなら、首元まで暖かく。") }
        if feels >= 30 { return String(localized: "涼しい服装で、飲み物も忘れずに。") }
        if weather.windSpeed.isFinite, weather.windSpeed >= 8, feels < 22 {
            return String(localized: "風が強め。風を通しにくい上着を。")
        }
        if let outlook = OutingForecast(weather: weather, now: now, live: true) {
            let remaining = outlook.stops.filter { !$0.tomorrow }
            // 夜は、直近の雨や冷え込みを優先したうえで明日の支度を手伝う。
            if remaining.isEmpty, feels > 12, peak.probability < 50,
               let nextHours = weather.maxPrecipitationProbability(withinHours: 2, now: rain.window.end),
               nextHours < 50 {
                if let snow = outlook.stops.first(where: { $0.forecast?.kind == .snow }) {
                    return String(localized: "\(snow.name)は雪。滑りにくい靴で。")
                }
                if let rain = outlook.stops.first(where: { $0.forecast?.kind.isDry == false }) {
                    return String(localized: "\(rain.name)は雨。濡れにくい靴で。")
                }
                if let morning = outlook.stops.first(where: { $0.hour == 8 })?.forecast,
                   let noon = outlook.stops.first(where: { $0.hour == 12 })?.forecast,
                   morning.temperature <= 15, noon.temperature - morning.temperature >= 6 {
                    return String(localized: "明日は朝と昼で気温差。脱ぎやすい上着を。")
                }
            }
            if let evening = remaining.first(where: { $0.hour == 18 })?.forecast {
                if evening.kind == .snow { return String(localized: "帰りは雪の予報。滑りにくい靴で。") }
                if !evening.kind.isDry { return String(localized: "帰りは雨の予報。濡れにくい靴で。") }
                if evening.temperature <= 15, weather.temperature - evening.temperature >= 5 {
                    return String(localized: "帰りは冷えそう。上着を一枚。")
                }
            }
            if let noon = remaining.first(where: { $0.hour == 12 })?.forecast,
               noon.temperature - weather.temperature >= 6, noon.temperature >= 16 {
                return String(localized: "昼は暖かくなりそう。脱ぎ着しやすい服で。")
            }
        }
        if peak.probability >= 50 { return nil }
        if feels <= 12 { return String(localized: "外はひんやり。上着を一枚。") }
        if let difference = highDifference(weather, now: rain.window.start, units: .celsius) {
            if difference <= -5 && feels < 20 { return String(localized: "昨日より一枚多めに着て出かけましょう。") }
            if difference >= 5 && weather.isDay { return String(localized: "脱ぎ着しやすい服がよさそうです。") }
        }
        return nil
    }

    static func line(for weather: WeatherBundle, rain: UmbrellaForecast) -> String? {
        let now = rain.window.start
        if weather.kind.isDry {
            // 傘のカードが示す時間帯と確率を、直前の一言で重ねない。
            if let peak = rain.peak {
                if peak.probability >= rainComingThreshold { return nil }
            } else if let chance = weather.maxPrecipitationProbability(withinHours: UmbrellaForecast.hours, now: now),
                      chance >= rainComingThreshold {
                return String(localized: "今後10時間に、降水確率\(Int(chance.rounded()))%の時間帯があります")
            }
            // 10時間の集計範囲より先にある予報には、別の時間帯だと明記する。
            let remainingHours = 12 - UmbrellaForecast.hours
            if let chance = weather.maxPrecipitationProbability(withinHours: remainingHours, now: rain.window.end),
               chance >= rainComingThreshold {
                return String(localized: "10〜12時間後に、降水確率\(Int(chance.rounded()))%の時間帯があります")
            }
            if rain.peak == nil || !weather.hasCompletePrecipitationForecast(withinHours: 12, now: now) {
                return String(localized: "今日の空を、ひと玉に")
            }
        }

        var pool = lines(for: weather.kind, isDay: weather.isDay)
        if weather.temperature >= 33 {
            pool = hotLines
        } else if weather.temperature <= 2 {
            pool = coldLines
        }
        // 日付でシードして、同じ日は同じセリフ・日が違えば変わる
        let key = DailyOrb.key(for: now) + weather.kind.label
        var generator = SeededRandom(seed: stableSeed(for: key))
        let index = Int(generator.next() * Double(pool.count)) % max(pool.count, 1)
        return pool[index]
    }

    /// 過去の空玉に対する一言(コレクションの詳細表示用)。
    /// その日と同じ日付シードを使うので、記録当日に表示された一言と概ね一致する。
    static func line(for orb: DailyOrb) -> String {
        var pool = lines(for: orb.kind, isDay: orb.timeOfDay != .night)
        if orb.tempMax >= 33 {
            pool = hotLines
        } else if orb.tempMax <= 2 {
            pool = coldLines
        }
        let key = orb.dateKey + orb.kind.label
        var generator = SeededRandom(seed: stableSeed(for: key))
        let index = Int(generator.next() * Double(pool.count)) % max(pool.count, 1)
        return pool[index]
    }

    private static let hotLines = [
        String(localized: "空玉、あつあつです"),
        String(localized: "今日の玉、湯気が出そう"),
        String(localized: "溶けそうなくらい暑いです"),
    ]

    private static let coldLines = [
        String(localized: "空玉、キンと冷えています"),
        String(localized: "今日の空、指先まで冷たそう"),
        String(localized: "凍える空をお届けします"),
    ]

    private static func lines(for kind: WeatherKind, isDay: Bool) -> [String] {
        switch kind {
        case .clear:
            return isDay
                ? [String(localized: "澄んだ空が広がっています"),
                   String(localized: "今日の玉、とびきり透明です"),
                   String(localized: "すっきり晴れた空です")]
                : [String(localized: "静かな夜の玉ができました"),
                   String(localized: "今日は星がよく見えそう"),
                   String(localized: "夜空がひときわ澄んでいます")]
        case .partlyCloudy:
            return [String(localized: "雲がゆっくり流れています"),
                    String(localized: "晴れと雲が入りまじる空"),
                    String(localized: "今日の玉、少しふわふわです")]
        case .cloudy:
            return [String(localized: "やわらかい光の一日です"),
                    String(localized: "今日の空、綿菓子みたい"),
                    String(localized: "雲に包まれた玉になりました")]
        case .fog:
            return [String(localized: "白い霧に包まれています"),
                    String(localized: "今日の玉、ぼんやり霞んでいます"),
                    String(localized: "視界の先が優しく滲む一日")]
        case .drizzle:
            return [String(localized: "こまかい雨が降っています"),
                    String(localized: "今日の玉、しっとり濡れています"),
                    String(localized: "小雨の空をひと玉に")]
        case .rain:
            return [String(localized: "雨粒が玉に閉じ込められました"),
                    String(localized: "今日はしっとりした一日です"),
                    String(localized: "雨音を楽しむ日にしましょう")]
        case .snow:
            return [String(localized: "粉雪が舞い込んだ玉です"),
                    String(localized: "今日の空、真っ白です"),
                    String(localized: "足元に気をつけてお出かけを")]
        case .thunderstorm:
            return [String(localized: "空が少し騒がしいようです"),
                    String(localized: "今日の玉、ぴりっとしています"),
                    String(localized: "雷の音にご注意ください")]
        }
    }
}
