import SwiftUI

/// 詳細情報の横スクロールカルーセル: 傘指数・体感温度・UV・風・湿度(視程含む)・気圧・日の出アーク
///
/// Apple 純正「天気」アプリの固定2列グリッドとは異なり、横スクロールの
/// カード列として提示する。先頭に純正アプリには無い「傘指数」を独自項目として置き、
/// 項目の組み合わせ自体も純正アプリの詳細グリッドと一致しないようにしている。
struct DetailsGrid: View {
    let weather: WeatherBundle
    let degrees: (Double) -> String
    /// 気温以外(風速・気圧・視程)も同じ単位系で表示するために受け取る
    var units: UnitSystem = .celsius

    /// カード幅・高さは文字サイズ設定に追従させる。
    /// 幅はスクロール領域内に収め、説明文が増えた分は高さで受け止める。
    @ScaledMetric(relativeTo: .body) private var cardWidth: CGFloat = 176
    @ScaledMetric(relativeTo: .body) private var cardMinHeight: CGFloat = 96

    /// 時間の欠けた予報から「傘は不要」などと判断しない。
    static func adviceProbability(hours: [HourForecast], limit: Int, now: Date) -> Double? {
        guard limit > 0 else { return nil }
        let cutoff = now.addingTimeInterval(-30 * 60)
        let window = Array(hours.filter { $0.date >= cutoff }.prefix(limit))
        guard window.count == limit,
              let first = window.first,
              first.date <= now.addingTimeInterval(3600),
              zip(window, window.dropFirst()).allSatisfy({ $0.1.date.timeIntervalSince($0.0.date) == 3600 })
        else { return nil }
        let probabilities = window.compactMap(\.precipitationProbability)
        guard probabilities.count == limit,
              probabilities.allSatisfy({ $0.isFinite && (0...100).contains($0) })
        else { return nil }
        return probabilities.max()
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                GlassCard(title: "傘指数", systemImage: "umbrella") {
                    // 「これから出かけて戻ってくるまで」の目安として、直近10時間の予報を見る
                    // (今日1日の最大値だと、夜の雨予報のせいで日中も高い数値のままになってしまう。
                    //  逆に短すぎると、すぐ先の時間ごとの予報と数値が食い違って見える)
                    UmbrellaIndexView(probability: Self.adviceProbability(hours: weather.hours, limit: 10, now: Date()))
                }
                .containerRelativeFrame(.horizontal) { availableWidth, _ in
                    min(cardWidth, availableWidth)
                }

                GlassCard(title: "洗濯指数", systemImage: "tshirt") {
                    // 朝に干して夕方取り込む想定で、直近14時間(日中いっぱい)の予報を見る
                    LaundryIndexView(
                        humidity: weather.humidity,
                        windSpeed: weather.windSpeed,
                        precipProbability: Self.adviceProbability(hours: weather.hours, limit: 14, now: Date())
                    )
                }
                .containerRelativeFrame(.horizontal) { availableWidth, _ in
                    min(cardWidth, availableWidth)
                }

                GlassCard(title: "体感温度", systemImage: "thermometer.medium") {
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
                .containerRelativeFrame(.horizontal) { availableWidth, _ in
                    min(cardWidth, availableWidth)
                }

                GlassCard(title: "UV指数", systemImage: "sun.max") {
                    UVGaugeView(value: weather.uvIndex)
                }
                .containerRelativeFrame(.horizontal) { availableWidth, _ in
                    min(cardWidth, availableWidth)
                }

                GlassCard(title: "風", systemImage: "wind") {
                    WindCompassView(direction: weather.windDirection, speed: weather.windSpeed, units: units)
                }
                .containerRelativeFrame(.horizontal) { availableWidth, _ in
                    min(cardWidth, availableWidth)
                }

                GlassCard(title: "湿度", systemImage: "humidity") {
                    HumidityView(value: weather.humidity, visibility: weather.visibility, units: units)
                }
                .containerRelativeFrame(.horizontal) { availableWidth, _ in
                    min(cardWidth, availableWidth)
                }

                GlassCard(title: "気圧", systemImage: "gauge.with.needle") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(format: "%.\(units.pressureFractionDigits)f", units.pressure(weather.pressure)))
                            .font(.system(.title, design: .rounded).weight(.semibold))
                            .foregroundStyle(.white)
                        + Text(" \(units.pressureUnit)")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.white.opacity(0.7))
                        Text(pressureComment)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.7))
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: cardMinHeight, alignment: .topLeading)
                }
                .containerRelativeFrame(.horizontal) { availableWidth, _ in
                    min(cardWidth, availableWidth)
                }

                GlassCard(title: "日の出・日の入り", systemImage: "sunrise") {
                    if let sunrise = weather.displaySunrise, let sunset = weather.displaySunset {
                        SunArcView(sunrise: sunrise, sunset: sunset, now: Date(), timeZone: weather.timeZone)
                    } else {
                        Text("データなし")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(minHeight: cardMinHeight, alignment: .topLeading)
                    }
                }
                .containerRelativeFrame(.horizontal) { availableWidth, _ in
                    min(cardWidth, availableWidth)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(weather.hasDistinctSunEvents
                    ? String(localized: "日の出 \(weather.sunrise.timeLabel(in: weather.timeZone))、日の入り \(weather.sunset.timeLabel(in: weather.timeZone))")
                    : "\(String(localized: "日の出・日の入り"))、\(String(localized: "データなし"))")
            }
            .scrollTargetLayout()
            .padding(.vertical, 2)
        }
        .scrollTargetBehavior(.viewAligned)
        .accessibilityIdentifier("weather.details")
    }

    private var apparentComment: String {
        let difference = weather.apparentTemperature - weather.temperature
        if difference >= 2 { return String(localized: "実際より暖かく感じます") }
        if difference <= -2 { return String(localized: "実際より寒く感じます") }
        return String(localized: "実際の気温とほぼ同じ体感です")
    }

    private var pressureComment: String {
        if weather.pressure >= 1020 { return String(localized: "高気圧・安定した天気") }
        if weather.pressure <= 1005 { return String(localized: "低気圧・天気の崩れに注意") }
        return String(localized: "標準的な気圧です")
    }
}

// MARK: - 傘指数(降水確率から「傘が要るか」を一言で伝える、そらだま独自の項目)

struct UmbrellaIndexView: View {
    @ScaledMetric(relativeTo: .body) private var cardMinHeight: CGFloat = 96
    let probability: Double?

    var valueText: String {
        probability.map { String(Int($0.rounded())) } ?? "—"
    }

    var accessibilityText: String {
        guard let probability else {
            return String(localized: "傘指数、情報なし。時間別予報が不足しています")
        }
        return String(localized: "これから数時間の降水確率\(Int(probability.rounded()))パーセント、\(judgement.0)")
    }

    private var judgement: (String, Color) {
        guard let probability else { return (String(localized: "時間別予報が不足しています"), Color.white.opacity(0.8)) }
        switch probability {
        case ..<20: return (String(localized: "不要でしょう"), Color(red: 0.55, green: 0.85, blue: 0.6))
        case 20..<50: return (String(localized: "念のため持って"), Color(red: 1.0, green: 0.82, blue: 0.4))
        default: return (String(localized: "傘が必須です"), Color(red: 0.55, green: 0.75, blue: 1.0))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(verbatim: valueText)
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white)
                if probability != nil {
                    Text("%")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            Text(judgement.0)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(judgement.1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: cardMinHeight, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

// MARK: - 洗濯指数(湿度・風・降水確率から外干しのしやすさを判定する、そらだま独自の項目)

struct LaundryIndexView: View {
    @ScaledMetric(relativeTo: .body) private var cardMinHeight: CGFloat = 96
    let humidity: Double
    let windSpeed: Double
    let precipProbability: Double?

    /// 降水確率が欠測なら、外干しに適した天気と判断せず採点しない。
    /// 値がある場合は従来どおり、湿度・風と合わせて0〜100で採点する。
    static func score(humidity: Double, windSpeed: Double, precipProbability: Double?) -> Int? {
        guard let precipProbability else { return nil }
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
            return String(localized: "洗濯指数、情報なし。時間別予報が不足しています")
        }
        return String(localized: "洗濯指数\(score)点、\(judgement.0)")
    }

    private var judgement: (String, Color) {
        guard let score else { return (String(localized: "時間別予報が不足しています"), Color.white.opacity(0.8)) }
        switch score {
        case 80...: return (String(localized: "よく乾きます"), Color(red: 0.55, green: 0.85, blue: 0.6))
        case 60..<80: return (String(localized: "外干しOK"), Color(red: 0.75, green: 0.88, blue: 0.55))
        case 40..<60: return (String(localized: "部屋干し推奨"), Color(red: 1.0, green: 0.82, blue: 0.4))
        case 20..<40: return (String(localized: "乾きにくいです"), Color(red: 1.0, green: 0.62, blue: 0.35))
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
            Text(judgement.0)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(judgement.1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: cardMinHeight, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

// MARK: - 日の出・日の入りリング

/// 日の出から日の入りまでの経過を円環リングで示す。
/// Apple 純正「天気」アプリの、横棒トラック上を太陽の玉が移動するアークとは異なり、
/// アプリ内の UV 指数(UVGaugeView)と同じ「リングゲージ」の語彙に統一した表現。
struct SunArcView: View {
    @ScaledMetric(relativeTo: .body) private var cardMinHeight: CGFloat = 96
    let sunrise: Date
    let sunset: Date
    let now: Date
    let timeZone: TimeZone

    private var progress: Double {
        let total = sunset.timeIntervalSince(sunrise)
        guard total > 0 else { return 0 }
        return (now.timeIntervalSince(sunrise) / total).clamped(to: 0...1)
    }

    var body: some View {
        HStack(spacing: 16) {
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

            VStack(alignment: .leading, spacing: 4) {
                // 夜明け前(now < sunrise)を「日中です」と誤表示しないよう3状態で判定
                Text(now < sunrise
                     ? String(localized: "夜明け前です")
                     : (now > sunset ? String(localized: "日没しました") : String(localized: "日中です")))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                Text("日の出 \(sunrise.timeLabel(in: timeZone))")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
                Text("日の入り \(sunset.timeLabel(in: timeZone))")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: cardMinHeight, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("日の出 \(sunrise.timeLabel(in: timeZone))、日の入り \(sunset.timeLabel(in: timeZone))")
    }
}

// MARK: - 風向インジケーター

/// 風向を示す矢印バッジ。(Apple 純正「天気」アプリの目盛り付きコンパスとは異なる、
/// バッジ+テキストのシンプルな表現)
struct WindCompassView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var cardMinHeight: CGFloat = 96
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
        // 負値・NaN でも配列外アクセスしないよう 0..<360 に正規化してから方位に変換
        guard degrees.isFinite else { return names[0] }
        let normalized = (degrees.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        let index = Int(((normalized + 11.25) / 22.5).rounded(.down)) % 16
        return names[index]
    }

    /// 画面と同じ単位系で読み上げる。単位記号は VoiceOver が言語に応じて読み上げる。
    static func accessibilityText(direction: Double, speed: Double, units: UnitSystem) -> String {
        let displayedSpeed = Int(units.windSpeed(speed).rounded())
        return "\(String(localized: "風"))、\(directionName(direction))、\(displayedSpeed) \(units.windSpeedUnit)"
    }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.14))
                Image(systemName: "arrow.up")
                    .font(.system(.title2).weight(.bold))
                    .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 1.0))
                    .rotationEffect(.degrees(direction + 180))
                    .animation(reduceMotion ? nil : .spring(duration: 1.0), value: direction)
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 2) {
                Text(Self.directionName(direction))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                HStack(spacing: 3) {
                    Text(String(format: "%.0f", units.windSpeed(speed)))
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                        .foregroundStyle(.white)
                    Text(units.windSpeedUnit)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: cardMinHeight, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(direction: direction, speed: speed, units: units))
    }
}

// MARK: - UV インデックスリング

/// UV 指数を円形リングで示す独自デザイン。
/// (Apple 純正「天気」アプリの横棒ゲージとは異なるリング表現)
struct UVGaugeView: View {
    @ScaledMetric(relativeTo: .body) private var cardMinHeight: CGFloat = 96
    /// nil は欠測。0(弱い)と同じ見た目にせず「データなし」と伝える。
    let value: Double?

    static func level(for value: Double) -> (String, Color) {
        switch value {
        case ..<3:  return (String(localized: "低い"), Color(red: 0.45, green: 0.85, blue: 0.55))
        case 3..<6: return (String(localized: "中程度"), Color(red: 1.0, green: 0.85, blue: 0.40))
        case 6..<8: return (String(localized: "強い"), Color(red: 1.0, green: 0.60, blue: 0.30))
        case 8..<11: return (String(localized: "非常に強い"), Color(red: 0.95, green: 0.35, blue: 0.30))
        default:    return (String(localized: "極端に強い"), Color(red: 0.75, green: 0.40, blue: 0.95))
        }
    }

    private var level: (String, Color) {
        guard let value else {
            return (String(localized: "データなし"), Color.white.opacity(0.6))
        }
        return Self.level(for: value)
    }

    private var ringProgress: Double {
        guard let value else { return 0 }
        return (value / 11).clamped(to: 0...1)
    }

    /// 読み上げ用。欠測のときは数値を言わず「データなし」とだけ伝える。
    static func accessibilityText(value: Double?) -> String {
        let title = String(localized: "UV指数")
        guard let value else {
            return "\(title)、\(String(localized: "データなし"))"
        }
        return "\(title)、\(Int(value.rounded()))、\(level(for: value).0)"
    }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.18), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: ringProgress)
                    .stroke(level.1, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(value.map { String(Int($0.rounded())) } ?? "—")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 2) {
                Text(level.0)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(level.1)
                Text("UV指数")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: cardMinHeight, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityText(value: value))
    }
}

// MARK: - 湿度(視程を併記)

struct HumidityView: View {
    @ScaledMetric(relativeTo: .body) private var cardMinHeight: CGFloat = 96
    let value: Double
    var visibility: Double? = nil
    var units: UnitSystem = .celsius

    private var visibilityLabel: String? {
        guard let visibility else { return nil }
        let distance = units.distance(visibility).formatted(
            .number.precision(.fractionLength(1))
        )
        return String(localized: "視程 \(distance)\(units.distanceUnit)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(Int(value.rounded()))%")
                .font(.system(.title, design: .rounded).weight(.semibold))
                .foregroundStyle(.white)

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
                        .frame(width: (value / 100).clamped(to: 0...1) * proxy.size.width, height: 5)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 10)

            Text(value >= 75
                ? String(localized: "蒸し暑く感じられます")
                : value <= 35
                    ? String(localized: "乾燥しています")
                    : String(localized: "快適な湿度です"))
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
            if let visibilityLabel {
                Text(visibilityLabel)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: cardMinHeight, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            // 連結すると翻訳対象にならないので、補間を含む1つのキーにまとめる
            visibilityLabel.map { String(localized: "湿度\(Int(value.rounded()))パーセント、\($0)") }
                ?? String(localized: "湿度\(Int(value.rounded()))パーセント")
        )
    }
}
