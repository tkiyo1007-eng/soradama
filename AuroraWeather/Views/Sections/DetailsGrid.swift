import SwiftUI

struct UmbrellaForecast {
    static let hours = 10
    let window: DateInterval
    let peak: PrecipitationProbability.Peak?
    let kind: WeatherKind
    let rainOrSnow: Bool
    let rainTiming: RainTiming?
    let strength: RainStrength?

    init(weather: WeatherBundle, now: Date, live: Bool = true) {
        kind = weather.kind
        rainOrSnow = weather.isRainOrSnow
        window = DateInterval(start: now, duration: Double(Self.hours) * 3600)
        rainTiming = live ? RainTiming(weather: weather, window: window) : nil
        strength = live ? RainStrength.strongest(weather: weather, window: window) : nil
        peak = PrecipitationProbability.peak(hours: weather.hours, from: now, until: window.end)
    }

    var strengthBeforeDetail: Bool {
        guard let strength, let rainTiming, !rainTiming.startsWithRain else { return false }
        return strength.start < (rainTiming.second ?? window.end)
    }

    @MainActor var index: UmbrellaIndexView {
        UmbrellaIndexView(probability: peak?.probability, kind: kind, rainExpected: rainTiming != nil, rainOrSnow: rainOrSnow)
    }

    func linkedHour(in weather: WeatherBundle) -> Date? {
        // 天気の変わり目の列は、降水確率が欠測でも表示される。
        if let rainTiming { return rainTiming.first }
        guard let peak, peak.probability.rounded() > 0, peak.firstInterval != window else { return nil }
        return HourlyForecastCard.focusableHour(containing: peak.firstInterval.start, weather: weather, now: window.start)
    }
}

/// 傘の判断材料を画面上部にも表示する。詳細カードと同じ完全性判定を使う。
struct QuickRainSummary: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    let weather: WeatherBundle
    let forecast: UmbrellaForecast
    var onShowHour: ((Date) -> Void)?
    var backgroundTint: Color?

    struct PeakTiming {
        let clocks: (start: String, end: String)?
        let description: String
    }

    static func timing(for peak: PrecipitationProbability.Peak, window: DateInterval,
                       timeZone: TimeZone, locale: Locale) -> PeakTiming? {
        guard peak.probability.rounded() > 0 else { return nil }
        if peak.firstInterval == window {
            return PeakTiming(clocks: nil, description: String(localized: "10時間を通して同じ確率", locale: locale))
        }
        let interval = peak.firstInterval
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        let changesOffset = timeZone.secondsFromGMT(for: window.start) != timeZone.secondsFromGMT(for: window.end)
        formatter.setLocalizedDateFormatFromTemplate(changesOffset ? "jmOOOO" : "jm")
        func time(_ date: Date, relativeTo reference: Date) -> String {
            let clock = formatter.string(from: date)
            return calendar.isDate(date, inSameDayAs: reference) ? clock : String(localized: "明日 \(clock)", locale: locale)
        }
        let start = interval.start == window.start ? String(localized: "今", locale: locale) : time(interval.start, relativeTo: window.start)
        let end = time(interval.end, relativeTo: interval.start)
        let description = peak.occursAgain
            ? String(localized: "最初のピークは\(start)〜\(end)", locale: locale)
            : String(localized: "ピークは\(start)〜\(end)", locale: locale)
        // 「18〜20時」は、同じ現地日の整時を24時間表記で示せる場合だけ使う。
        // 日付・分・時差や午前／午後の情報を持つ範囲は、元の表記を保つ。
        if locale.language.languageCode?.identifier == "ja", locale.hourCycle == .zeroToTwentyThree,
           !changesOffset, calendar.isDate(window.start, inSameDayAs: interval.end),
           calendar.dateInterval(of: .hour, for: interval.start)?.start == interval.start,
           calendar.dateInterval(of: .hour, for: interval.end)?.start == interval.end {
            let startHour = calendar.component(.hour, from: interval.start).formatted(.number.locale(locale))
            let endHour = calendar.component(.hour, from: interval.end).formatted(.number.locale(locale))
            return PeakTiming(clocks: (interval.start == window.start ? start : startHour, "\(endHour)時"),
                              description: description)
        }
        return PeakTiming(clocks: (start, end), description: description)
    }

    func message(locale: Locale) -> (headline: String, chance: String, note: String?, label: String) {
        let window = forecast.window
        let peak = forecast.peak
        let probability = PrecipitationProbability.displayedInteger(peak?.probability)
        let advice = UmbrellaAdvice(probability: probability, kind: forecast.kind, rainOrSnow: forecast.rainOrSnow)
        let strength = strengthText(locale: locale)
        let chance = probability.map { String(localized: "今後10時間の最大降水確率 \($0)%", locale: locale) } ?? String(localized: "今後10時間の最大降水確率は不明", locale: locale)
        if let rain = forecast.rainTiming {
            let text = rain.text(now: window.start, weather: weather, locale: locale)
            let reminder = forecast.kind.isDry ? String(localized: "折りたたみ傘があると安心", locale: locale) : advice.headline(during: nil)
            let detail = text.detail ?? reminder
            let spokenChance = probability.map { String(localized: "今後10時間の最大降水確率\($0)パーセント", locale: locale) } ?? chance
            let lines = forecast.strengthBeforeDetail
                ? [text.title, strength, detail, spokenChance] : [text.title, detail, strength, spokenChance]
            let label = lines.compactMap { $0 }.joined(separator: " · ")
            return (detail, chance, text.title, label)
        }
        let timing = peak.flatMap { Self.timing(for: $0, window: window, timeZone: weather.timeZone, locale: locale) }
        let headline = advice.headline(during: timing?.clocks)
        let spokenAdvice = peak == nil ? [headline, chance].joined(separator: " · ") : forecast.index.accessibilityText
        let label = [timing?.description, spokenAdvice, strength].compactMap { $0 }.joined(separator: " · ")
        var supportingNote: String? {
            guard let peak, probability != 0 else { return nil }
            if !forecast.kind.isDry { return timing?.description }
            if peak.occursAgain { return String(localized: "同じ確率の時間帯がほかにもあります") }
            return timing?.clocks == nil ? timing?.description : nil
        }
        return (headline, chance, supportingNote, label)
    }

    private func strengthText(locale: Locale) -> String? {
        guard let strength = forecast.strength else { return nil }
        let reference = forecast.rainTiming.map { $0.first <= strength.start ? $0.first : forecast.window.start }
        return strength.summary(now: reference ?? forecast.window.start, weather: weather, locale: locale)
    }

    var body: some View {
        let (headline, chance, supportingNote, label) = message(locale: locale)
        let target = forecast.linkedHour(in: weather)
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let target, let onShowHour {
                    Button { onShowHour(target) } label: {
                        summary(headline: headline, chance: chance, note: supportingNote, linked: true)
                    }
                    .buttonStyle(SkyPress())
                    .accessibilityHint("この時間帯の予報を見る")
                } else {
                    summary(headline: headline, chance: chance, note: supportingNote, linked: false)
                        .accessibilityElement(children: .ignore)
                }
            }
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityIdentifier("weather.quickRainSummary")
            if showsChance && separateChance {
                // The button already includes the probability in its spoken summary.
                Text(verbatim: chance)
                    .font(.footnote.weight(.medium).monospacedDigit())
                    .foregroundStyle(weather.isDay ? DaylightPalette.ink : .white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
    }

    private var showsChance: Bool {
        forecast.rainTiming == nil || forecast.peak == nil || onShowHour == nil
    }

    private var separateChance: Bool {
        dynamicTypeSize.isAccessibilitySize && forecast.strength != nil
    }

    private func summary(headline: String, chance: String, note: String?, linked: Bool) -> some View {
        // 雨の変わり目を優先。時刻が分からないときは従来の傘の案内を使う。
        let showPeak = !forecast.kind.isDry && forecast.peak?.firstInterval != forecast.window
        let leadingTime = forecast.rainTiming != nil || showPeak ? note : nil
        let strengthLine = strengthText(locale: locale).map {
            Text(verbatim: $0)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(weather.isDay ? DaylightPalette.accent : Color(red: 0.68, green: 0.92, blue: 1))
        }
        let lines = VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: leadingTime ?? headline)
                .font(dynamicTypeSize.isAccessibilitySize ? .subheadline.bold() : .headline.bold())
            if forecast.strengthBeforeDetail { strengthLine }
            if leadingTime != nil {
                Text(verbatim: headline).font(.subheadline.weight(.medium))
            }
            if !forecast.strengthBeforeDetail { strengthLine }
            if showsChance && !separateChance {
                Text(verbatim: chance).font(.footnote.weight(.medium).monospacedDigit())
            }
            if leadingTime == nil, let note, forecast.peak?.firstInterval != forecast.window {
                Text(verbatim: note).font(.caption)
            }
        }
        .multilineTextAlignment(.leading)
        return HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                if !dynamicTypeSize.isAccessibilitySize {
                    HStack(spacing: 10) {
                        Image(systemName: "umbrella.fill")
                            .font(.body.weight(.medium))
                            .foregroundStyle(weather.isDay ? DaylightPalette.accent : Color(red: 0.58, green: 0.90, blue: 1))
                            .accessibilityHidden(true)
                        lines
                    }
                    .fixedSize()
                }
                lines.fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if linked {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(weather.isDay ? DaylightPalette.ink : .white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .background(backgroundTint ?? (weather.isDay ? DaylightPalette.sky : Color(red: 0.065, green: 0.13, blue: 0.25)),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// 現在の天気コードと、この先の降水確率は別の予報。雨や雪の予報に
/// 「傘は不要」と添えず、時間帯と確率はそのまま併記する。
private enum UmbrellaAdvice {
    case unavailable, low, possible, likely
    case precipitation(String)

    init(probability: Int?, kind: WeatherKind?, rainOrSnow: Bool) {
        if rainOrSnow {
            self = .precipitation(String(localized: "雨か雪の予報。雨具を忘れずに"))
            return
        }
        switch kind {
        case .rain: self = .precipitation(String(localized: "雨の予報。傘を忘れずに")); return
        case .drizzle: self = .precipitation(String(localized: "霧雨の予報。雨具を忘れずに")); return
        case .snow: self = .precipitation(String(localized: "雪の予報。傘かフード付きの上着を")); return
        case .thunderstorm: self = .precipitation(String(localized: "雷雨の予報。外出は慎重に")); return
        default: break
        }
        guard let probability else { self = .unavailable; return }
        switch probability {
        case ..<20: self = .low
        case 20..<50: self = .possible
        default: self = .likely
        }
    }

    func headline(during clocks: (start: String, end: String)?) -> String {
        if let (start, end) = clocks {
            switch self {
            case .likely: return String(localized: "\(start)〜\(end)は傘を")
            case .possible: return String(localized: "\(start)〜\(end)は折りたたみ傘を")
            case .low: return String(localized: "降水確率は低め。いちばん高いのは\(start)〜\(end)")
            case .unavailable, .precipitation: break
            }
        }
        switch self {
        case .precipitation(let message): return message
        case .likely: return String(localized: "出かけるなら傘を")
        case .possible: return String(localized: "折りたたみ傘があると安心")
        case .low: return String(localized: "雨や雪の可能性は低め")
        case .unavailable: return String(localized: "時間別予報が不足しています")
        }
    }
}

// 文字はDynamic Typeに追従する。余白まで拡大すると縦並びで値の下に空白が残る。
private let cardMinHeight: CGFloat = 96

/// 傘・洗濯指数、体感温度、UV、風、湿度・視程、気圧、日の出・日の入りを表示する。
///
/// Apple 純正「天気」アプリの固定2列グリッドとは異なり、横スクロールの
/// カード列として提示する。先頭に純正アプリには無い「傘指数」を独自項目として置き、
/// 項目の組み合わせ自体も純正アプリの詳細グリッドと一致しないようにしている。
struct DetailsGrid: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    let weather: WeatherBundle
    let degrees: (Double) -> String
    /// 気温以外(風速・気圧・視程)も同じ単位系で表示するために受け取る
    var units: UnitSystem = .celsius
    var now: Date = .now

    /// カード幅は文字サイズ設定に追従させる。
    /// 幅はスクロール領域内に収め、説明文が増えた分は高さで受け止める。
    @ScaledMetric(relativeTo: .body) private var cardWidth: CGFloat = 176

    private var sunReferenceTime: Date {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-SoradamaQAPreviousSunDay") {
            return weather.sunrise.addingTimeInterval(2 * 86_400)
        }
        #endif
        return now
    }

    /// 時間の欠けた予報から「傘は不要」などと判断しない。
    static func adviceProbability(hours: [HourForecast], limit: Int, now: Date) -> Double? {
        guard limit > 0 else { return nil }
        return PrecipitationProbability.completeMaximum(hours: hours, from: now, until: now.addingTimeInterval(Double(limit) * 3600))
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 14) {
                    cards
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        cards
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 2)
                }
                .fixedSize(horizontal: false, vertical: true)
                .scrollTargetBehavior(.viewAligned)
                .accessibilityIdentifier("weather.details")
            }
        }
    }

    @ViewBuilder private var cards: some View {
        detailCard(title: "傘指数", systemImage: "umbrella") {
            // 「これから出かけて戻ってくるまで」の目安として、直近10時間の予報を見る
            // (今日1日の最大値だと、夜の雨予報のせいで日中も高い数値のままになってしまう。
            //  逆に短すぎると、すぐ先の時間ごとの予報と数値が食い違って見える)
            UmbrellaForecast(weather: weather, now: now).index
        }

        detailCard(title: "洗濯指数", systemImage: "tshirt") {
            // 朝に干して夕方取り込む想定で、直近14時間(日中いっぱい)の予報を見る
            LaundryIndexView(
                humidity: weather.humidity,
                windSpeed: weather.windSpeed,
                precipProbability: Self.adviceProbability(hours: weather.hours, limit: LaundryIndexView.forecastHours, now: now)
            )
        }

        detailCard(title: "体感温度", systemImage: "thermometer.medium") {
            VStack(alignment: .leading, spacing: 6) {
                Text(degrees(weather.apparentTemperature))
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white)
                Text(apparentComment)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 0)
            }
            .frame(minHeight: cardMinHeight, alignment: .topLeading)
        }

        detailCard(title: "UV指数", systemImage: "sun.max") {
            UVGaugeView(value: weather.uvIndex)
        }

        detailCard(title: "風", systemImage: "wind") {
            WindCompassView(direction: weather.windDirection, speed: weather.windSpeed, units: units)
        }

        detailCard(title: "湿度", systemImage: "humidity") {
            HumidityView(value: weather.humidity, visibility: weather.visibility, units: units)
        }

        detailCard(title: "気圧", systemImage: "gauge.with.needle") {
            VStack(alignment: .leading, spacing: 6) {
                if Self.isValidPressure(weather.pressure) {
                    Text(String(format: "%.\(units.pressureFractionDigits)f", units.pressure(weather.pressure)))
                        .font(.system(.title, design: .rounded).weight(.semibold))
                        .foregroundStyle(.white)
                    + Text(" \(units.pressureUnit)")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                    Text(Self.pressureComment(for: weather.pressure))
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    Text("データなし")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.7))
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: cardMinHeight, alignment: .topLeading)
        }
        .accessibilityIdentifier("weather.details.pressure")

        detailCard(title: "日の出・日の入り", systemImage: "sunrise") {
            if let sunrise = weather.displaySunrise, let sunset = weather.displaySunset {
                SunArcView(sunrise: sunrise, sunset: sunset, now: sunReferenceTime, timeZone: weather.timeZone)
            } else {
                Text("データなし")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(minHeight: cardMinHeight, alignment: .topLeading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(weather.hasDistinctSunEvents
            ? SunArcView.accessibilityText(sunrise: weather.sunrise, sunset: weather.sunset, now: sunReferenceTime, timeZone: weather.timeZone, locale: locale)
            : "\(String(localized: "日の出・日の入り"))、\(String(localized: "データなし"))")
    }

    @ViewBuilder private func detailCard<Content: View>(
        title: LocalizedStringKey,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let card = GlassCard(title: title, systemImage: systemImage, content: content)
            .monospacedDigit()
        if dynamicTypeSize.isAccessibilitySize {
            card
        } else {
            card.containerRelativeFrame(.horizontal) { availableWidth, _ in
                min(cardWidth, availableWidth)
            }
        }
    }

    private var apparentComment: String {
        let difference = weather.apparentTemperature - weather.temperature
        if difference >= 2 { return String(localized: "実際より暖かく感じます") }
        if difference <= -2 { return String(localized: "実際より寒く感じます") }
        return String(localized: "実際の気温とほぼ同じ体感です")
    }

    static func isValidPressure(_ pressure: Double) -> Bool {
        pressure.isFinite && pressure > 0 && Int(exactly: pressure.rounded()) != nil
    }

    static func pressureComment(for pressure: Double) -> String {
        if pressure >= 1020 { return String(localized: "気圧は高めです") }
        if pressure <= 1005 { return String(localized: "気圧は低めです") }
        return String(localized: "標準的な気圧です")
    }
}

// MARK: - 傘指数(降水確率から「傘が要るか」を一言で伝える、そらだま独自の項目)

struct UmbrellaIndexView: View {
    static var timeframeText: String { String(localized: "今後10時間の最大降水確率") }
    let probability: Double?
    var kind: WeatherKind?
    var rainExpected = false
    var rainOrSnow = false

    private var validProbability: Double? {
        PrecipitationProbability.valid(probability)
    }

    var valueText: String {
        validProbability.map { String(Int($0.rounded())) } ?? "—"
    }

    var accessibilityText: String {
        guard let probability = validProbability else {
            if kind?.isDry == false {
                return [judgement.0, String(localized: "今後10時間の最大降水確率は不明")].joined(separator: " · ")
            }
            return String(localized: "傘指数、情報なし。時間別予報が不足しています")
        }
        return String(localized: "今後10時間の最大降水確率\(Int(probability.rounded()))パーセント、\(judgement.0)")
    }

    private var judgement: (String, Color) {
        switch UmbrellaAdvice(probability: PrecipitationProbability.displayedInteger(probability), kind: kind, rainOrSnow: rainOrSnow) {
        case .precipitation(let message): return (message, Color(red: 0.7, green: 0.86, blue: 1))
        case .low where rainExpected: return (String(localized: "念のため持って"), Color(red: 1.0, green: 0.82, blue: 0.4))
        case .low: return (String(localized: "不要でしょう"), Color(red: 0.55, green: 0.85, blue: 0.6))
        case .possible: return (String(localized: "念のため持って"), Color(red: 1.0, green: 0.82, blue: 0.4))
        case .unavailable: return (String(localized: "時間別予報が不足しています"), Color.white.opacity(0.8))
        case .likely: return (String(localized: "傘の携帯をおすすめ"), Color(red: 0.55, green: 0.75, blue: 1.0))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(verbatim: valueText)
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white)
                if validProbability != nil {
                    Text("%")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            Text(Self.timeframeText)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Text(judgement.0)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(judgement.1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: cardMinHeight, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier("weather.details.umbrellaValue")
    }
}

// MARK: - 洗濯指数(湿度・風・降水確率から外干しのしやすさを判定する、そらだま独自の項目)

struct LaundryIndexView: View {
    static let forecastHours = 14
    static var calculationExplanation: String {
        String(localized: "今後14時間の降水予報と取得した湿度・風から算出")
    }
    let humidity: Double
    let windSpeed: Double
    let precipProbability: Double?

    /// 降水確率が欠測なら、外干しに適した天気と判断せず採点しない。
    /// 値がある場合は従来どおり、湿度・風と合わせて0〜100で採点する。
    static func score(humidity: Double, windSpeed: Double, precipProbability: Double?) -> Int? {
        guard let precipProbability, precipProbability.isFinite, (0...100).contains(precipProbability),
              humidity.isFinite, (0...100).contains(humidity),
              windSpeed.isFinite, windSpeed >= 0 else { return nil }
        var value = 100.0
        value -= precipProbability * 0.9
        value -= max(0, humidity - 40) * 0.8
        value += min(windSpeed, 8) * 3
        return Int(value.clamped(to: 0...100).rounded())
    }

    private var score: Int? {
        Self.score(humidity: humidity, windSpeed: windSpeed, precipProbability: precipProbability)
    }

    var valueText: String {
        score.map { String($0) } ?? "—"
    }

    var accessibilityText: String {
        guard let score else {
            return precipProbability == nil ? String(localized: "洗濯指数、情報なし。時間別予報が不足しています") : String(localized: "洗濯指数、情報なし")
        }
        return String(localized: "洗濯指数\(score)点、今後14時間の降水予報と取得した湿度・風から算出、\(judgement.0)")
    }

    private var judgement: (String, Color) {
        guard let score else { return (precipProbability == nil ? String(localized: "時間別予報が不足しています") : String(localized: "データなし"), Color.white.opacity(0.8)) }
        switch score {
        case 80...: return (String(localized: "乾きやすそう"), Color(red: 0.55, green: 0.85, blue: 0.6))
        case 60..<80: return (String(localized: "外干しできそう"), Color(red: 0.75, green: 0.88, blue: 0.55))
        case 40..<60: return (String(localized: "部屋干し推奨"), Color(red: 1.0, green: 0.82, blue: 0.4))
        case 20..<40: return (String(localized: "乾きにくそう"), Color(red: 1.0, green: 0.62, blue: 0.35))
        default: return (String(localized: "外干しは控えて"), Color(red: 0.60, green: 0.75, blue: 1.0))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(verbatim: valueText)
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white)
                if score != nil {
                    Text("点")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            Text(Self.calculationExplanation)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Text(judgement.0)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(judgement.1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: cardMinHeight, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier("weather.details.laundryValue")
    }
}

// MARK: - 日の出・日の入りリング

/// 日の出から日の入りまでの経過を円環リングで示す。
/// Apple 純正「天気」アプリの、横棒トラック上を太陽の玉が移動するアークとは異なり、
/// アプリ内の UV 指数(UVGaugeView)と同じ「リングゲージ」の語彙に統一した表現。
struct SunArcView: View {
    @Environment(\.locale) private var locale
    let sunrise: Date
    let sunset: Date
    let now: Date
    let timeZone: TimeZone

    static func eventsAreToday(sunrise: Date, sunset: Date, now: Date, timeZone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.isDate(sunrise, inSameDayAs: now) && calendar.isDate(sunset, inSameDayAs: now)
    }

    static func canShowDaylightProgress(sunrise: Date, sunset: Date, now: Date, timeZone: TimeZone) -> Bool {
        sunrise < sunset && eventsAreToday(sunrise: sunrise, sunset: sunset, now: now, timeZone: timeZone)
    }

    static func eventTime(_ date: Date, includeDate: Bool, timeZone: TimeZone, locale: Locale) -> String {
        includeDate ? OfflineBanner.fetchedAtLabel(date, timeZone: timeZone, locale: locale) : date.timeLabel(in: timeZone)
    }

    static func accessibilityText(sunrise: Date, sunset: Date, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        let includeDate = !eventsAreToday(sunrise: sunrise, sunset: sunset, now: now, timeZone: timeZone)
        let rise = eventTime(sunrise, includeDate: includeDate, timeZone: timeZone, locale: locale)
        let set = eventTime(sunset, includeDate: includeDate, timeZone: timeZone, locale: locale)
        return String(localized: "日の出 \(rise)、日の入り \(set)")
    }

    private var progress: Double {
        let total = sunset.timeIntervalSince(sunrise)
        guard total > 0 else { return 0 }
        return (now.timeIntervalSince(sunrise) / total).clamped(to: 0...1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if Self.canShowDaylightProgress(sunrise: sunrise, sunset: sunset, now: now, timeZone: timeZone) {
              ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        LinearGradient(
                            colors: [Color(red: 1.0, green: 0.72, blue: 0.35), Color(red: 1.0, green: 0.88, blue: 0.55)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                WeatherIconView(kind: .clear, isDay: true)
                    .frame(width: 22, height: 22)
            }
              .frame(width: 52, height: 52)
            }

            VStack(alignment: .leading, spacing: 4) {
                // 夜明け前(now < sunrise)を「日中です」と誤表示しないよう3状態で判定
                if Self.canShowDaylightProgress(sunrise: sunrise, sunset: sunset, now: now, timeZone: timeZone) {
                    Text(now < sunrise
                         ? String(localized: "夜明け前です")
                         : (now > sunset ? String(localized: "日没しました") : String(localized: "日中です")))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                }
                if Self.eventsAreToday(sunrise: sunrise, sunset: sunset, now: now, timeZone: timeZone) {
                    Text("日の出 \(sunrise.timeLabel(in: timeZone))")
                    Text("日の入り \(sunset.timeLabel(in: timeZone))")
                } else {
                    Text("日の出").fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: Self.eventTime(sunrise, includeDate: true, timeZone: timeZone, locale: locale)).fixedSize(horizontal: false, vertical: true)
                    Text("日の入り").fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: Self.eventTime(sunset, includeDate: true, timeZone: timeZone, locale: locale)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.65))
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: cardMinHeight, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(sunrise: sunrise, sunset: sunset, now: now, timeZone: timeZone, locale: locale))
    }
}

// MARK: - 風向インジケーター

/// 風向を示す矢印バッジ。(Apple 純正「天気」アプリの目盛り付きコンパスとは異なる、
/// バッジ+テキストのシンプルな表現)
struct WindCompassView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let direction: Double // 風が「吹いてくる」方角(度)
    let speed: Double     // m/s(表示時に units で変換する)
    var units: UnitSystem = .celsius

    /// 表示と VoiceOver の両方で使う、ローカライズ済みの16方位名。
    static func directionName(_ degrees: Double) -> String {
        let names = [
            String(localized: "北"), String(localized: "北北東"),
            String(localized: "北東"), String(localized: "東北東"),
            String(localized: "東"), String(localized: "東南東"),
            String(localized: "南東"), String(localized: "南南東"),
            String(localized: "南"), String(localized: "南南西"),
            String(localized: "南西"), String(localized: "西南西"),
            String(localized: "西"), String(localized: "西北西"),
            String(localized: "北西"), String(localized: "北北西"),
        ]
        // 負値も正規化し、不正な風向は北として扱わない。
        guard degrees.isFinite else { return String(localized: "データなし") }
        let normalized = (degrees.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        let index = Int(((normalized + 11.25) / 22.5).rounded(.down)) % 16
        return names[index]
    }

    static func displayedSpeed(_ speed: Double, units: UnitSystem) -> Int? {
        guard speed.isFinite, speed >= 0 else { return nil }
        return Int(exactly: units.windSpeed(speed).rounded())
    }

    /// 画面と同じ単位系で読み上げる。単位記号は VoiceOver が言語に応じて読み上げる。
    static func accessibilityText(direction: Double, speed: Double, units: UnitSystem) -> String {
        let speedText = displayedSpeed(speed, units: units).map { "\($0) \(units.windSpeedUnit)" } ?? String(localized: "データなし")
        return "\(String(localized: "風"))、\(directionName(direction))、\(speedText)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.14))
                if direction.isFinite {
                    Image(systemName: "arrow.up")
                        .font(.system(.title2).weight(.bold))
                        .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 1.0))
                        .rotationEffect(.degrees(direction.truncatingRemainder(dividingBy: 360) + 180))
                        .animation(reduceMotion ? nil : .spring(duration: 1.0), value: direction)
                }
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 2) {
                Text(Self.directionName(direction))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                HStack(spacing: 3) {
                    Text(Self.displayedSpeed(speed, units: units).map(String.init) ?? "—")
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                        .foregroundStyle(.white)
                    if Self.displayedSpeed(speed, units: units) != nil { Text(units.windSpeedUnit)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85)) }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: cardMinHeight, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(direction: direction, speed: speed, units: units))
    }
}

// MARK: - UV インデックスリング

/// UV 指数を円形リングで示す独自デザイン。
/// (Apple 純正「天気」アプリの横棒ゲージとは異なるリング表現)
struct UVGaugeView: View {
    @ScaledMetric(relativeTo: .title3) private var ringSize: CGFloat = 52
    /// nil は欠測。0(弱い)と同じ見た目にせず「データなし」と伝える。
    let value: Double?

    static func validValue(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0,
              Int(exactly: value.rounded()) != nil else { return nil }
        return value
    }

    static func level(for value: Double) -> (String, Color) {
        // 数値と同じ丸め方で分類し、境界付近で「3・低い」のような矛盾を避ける。
        switch value.rounded() {
        case ..<3:  return (String(localized: "低い"), Color(red: 0.45, green: 0.85, blue: 0.55))
        case 3..<6: return (String(localized: "中程度"), Color(red: 1.0, green: 0.85, blue: 0.40))
        case 6..<8: return (String(localized: "強い"), Color(red: 1.0, green: 0.60, blue: 0.30))
        case 8..<11: return (String(localized: "非常に強い"), Color(red: 1.0, green: 0.62, blue: 0.54))
        default:    return (String(localized: "極端に強い"), Color(red: 0.85, green: 0.70, blue: 1.00))
        }
    }

    private var level: (String, Color) {
        guard let value = Self.validValue(value) else {
            return (String(localized: "データなし"), Color.white.opacity(0.6))
        }
        return Self.level(for: value)
    }

    private var ringProgress: Double {
        guard let value = Self.validValue(value) else { return 0 }
        return (value / 11).clamped(to: 0...1)
    }

    /// 読み上げ用。欠測のときは数値を言わず「データなし」とだけ伝える。
    static func accessibilityText(value: Double?) -> String {
        let title = String(localized: "UV指数")
        guard let value = validValue(value), let integer = Int(exactly: value.rounded()) else {
            return "\(title)、\(String(localized: "データなし"))"
        }
        return "\(title)、\(integer)、\(level(for: value).0)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if Self.validValue(value) != nil {
                    Circle()
                        .stroke(Color.white.opacity(0.18), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: ringProgress)
                        .stroke(level.1, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Text(Self.validValue(value).flatMap { Int(exactly: $0.rounded()) }.map(String.init) ?? "—")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: ringSize, height: ringSize)

            VStack(alignment: .leading, spacing: 2) {
                Text(level.0)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(level.1)
                Text("UV指数")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(maxWidth: .infinity, minHeight: cardMinHeight, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(value: value))
    }
}

// MARK: - 湿度(視程を併記)

struct HumidityView: View {
    let value: Double
    var visibility: Double? = nil
    var units: UnitSystem = .celsius

    static func validValue(_ value: Double) -> Double? {
        value.isFinite && (0...100).contains(value) ? value : nil
    }

    static func valueText(_ value: Double) -> String {
        validValue(value).map { "\(Int($0.rounded()))%" } ?? "—"
    }

    static func description(for value: Double) -> String? {
        guard let value = validValue(value) else { return String(localized: "データなし") }
        switch value.rounded() {
        case 75...: return String(localized: "湿度が高めです")
        case ...35: return String(localized: "湿度が低めです")
        default: return nil
        }
    }

    var accessibilityText: String {
        guard let value = Self.validValue(value) else {
            let missing = "\(String(localized: "湿度"))、\(String(localized: "データなし"))"
            return visibilityLabel.map { "\(missing)、\($0)" } ?? missing
        }
        let measurement = visibilityLabel.map { String(localized: "湿度\(Int(value.rounded()))パーセント、\($0)") }
            ?? String(localized: "湿度\(Int(value.rounded()))パーセント")
        return Self.description(for: value).map { "\(measurement)、\($0)" } ?? measurement
    }

    private var visibilityLabel: String? {
        guard let visibility, visibility.isFinite, visibility >= 0 else { return nil }
        let distance = units.distance(visibility).formatted(
            .number.precision(.fractionLength(1))
        )
        return String(localized: "視程 \(distance)\(units.distanceUnit)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.valueText(value))
                .font(.system(.title, design: .rounded).weight(.semibold))
                .foregroundStyle(.white)

            if let humidity = Self.validValue(value) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.black.opacity(0.25))
                            .frame(height: 5)
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.45, green: 0.75, blue: 1.0), Color(red: 0.30, green: 0.55, blue: 0.95)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: humidity / 100 * proxy.size.width, height: 5)
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                }
                .frame(height: 10)
            }

            if let description = Self.description(for: value) {
                Text(description)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
            }
            if let visibilityLabel {
                Text(visibilityLabel)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.85))
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: cardMinHeight, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}
