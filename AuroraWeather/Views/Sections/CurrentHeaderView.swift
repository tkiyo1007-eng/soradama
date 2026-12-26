import SwiftUI

/// 画面上部の現在気温ヘッダー。スクロール量に応じて縮小・フェードする。
struct CurrentHeaderView: View {
    /// 気温の巨大表示。文字サイズ設定に追従しつつ、極端に大きくならないよう上限を設ける
    @ScaledMetric(relativeTo: .largeTitle) private var bigTempSize: CGFloat = 108
    @Environment(\.seasonalContext) private var seasonal
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var units: UnitSystem = .celsius
    let placeName: String
    let isCurrentLocation: Bool
    let weather: WeatherBundle
    let degrees: (Double) -> String
    let collapseProgress: Double // 0 = 展開, 1 = 折りたたみ
    var now: Date = .now
    var isCached = false

    var showsLastKnownLocation = false
    @State private var recentMove: Date?
    @State private var recentChange: Date?
    var checkingLocation = false
    var locationCheckedAt: Date?
    var movedAt: Date?
    var retryLocation: (() -> Void)?
    var rainAlertsPaused = false
    var morningAlertsPaused = false
    var rainWindow: RainAlertPlan.Window?
    var onChoosePlace: (() -> Void)?
    var onOpenRadar: (() -> Void)?
    var onShowHour: ((Date) -> Void)?

    /// 今日の日別予報がない場合は、現在気温を最高・最低として補わない。
    /// 現地日付の選択を一度だけ行い、表示と読み上げで同じ結果を使う。
    static func temperatureSummary(
        placeName: String,
        weather: WeatherBundle,
        degrees: (Double) -> String,
        now: Date,
        isCached: Bool = false
    ) -> (high: String, low: String, hasDailyForecast: Bool, accessibilityLabel: String) {
        let day = weather.dayForecast(for: now)
        let high = day.map { degrees($0.tempMax) } ?? "—"
        let low = day.map { degrees($0.tempMin) } ?? "—"
        let label: String
        if isCached, day != nil {
            label = String(localized: "保存済みの天気、\(placeName)、\(weather.currentLabel)、\(degrees(weather.temperature))、最高\(high)、最低\(low)")
        } else if isCached {
            label = String(localized: "保存済みの天気、\(placeName)、\(weather.currentLabel)、\(degrees(weather.temperature))、今日の最高・最低気温は情報なし")
        } else if day != nil {
            label = String(localized: "\(placeName)、\(weather.currentLabel)、現在\(degrees(weather.temperature))、最高\(high)、最低\(low)")
        } else {
            label = String(localized: "\(placeName)、\(weather.currentLabel)、現在\(degrees(weather.temperature))、今日の最高・最低気温は情報なし")
        }
        return (high, low, day != nil, label)
    }

    static func showsCompactWeather(at collapseProgress: Double) -> Bool {
        collapseProgress >= 0.60
    }

    static func accessibilityLabel(summary: String, voice: String?, collapseProgress: Double) -> String {
        guard let voice, !showsCompactWeather(at: collapseProgress) else { return summary }
        return String(localized: "\(summary)、\(voice)")
    }

    var body: some View {
        let summary = Self.temperatureSummary(placeName: placeName, weather: weather, degrees: degrees, now: now, isCached: isCached)
        let live = !isCached && !(isCurrentLocation && showsLastKnownLocation)
        let rain = UmbrellaForecast(weather: weather, now: now, live: live)
        let comparison = live ? OrbVoice.highDifference(weather, now: now, units: units).map(OrbVoice.highComparison) : nil
        let voice = live
            ? OrbVoice.outingTip(for: weather, rain: rain) ?? (weather.kind.isDry ? OrbVoice.line(for: weather, rain: rain) : nil)
            : nil
        let spokenDetails = [comparison, voice].compactMap { $0 }.joined(separator: locale.language.languageCode?.identifier == "ja" ? "、" : ", ")
        let showsCompactWeather = Self.showsCompactWeather(at: collapseProgress)
        let dayScene = seasonal.winterOrbScene(for: weather)
        let light = SkyLight(weather)
        let appearance = ForecastOrbAppearance(weather: weather)
        let inset = light.controlTint
        let place = placeButton(tint: inset)
        let frameID = dayScene?.rawValue ?? weather.kind.rawValue + appearance.timeOfDay.rawValue
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                if isCached || textSize.isAccessibilitySize {
                    place
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            place.fixedSize()
                            Spacer(minLength: 0)
                            WeatherDataTimeStamp(date: weather.fetchedAt, timeZone: weather.timeZone,
                                                 isDay: weather.isDay, besidePlace: true)
                                .monospacedDigit()
                                .fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            place
                            stamp
                        }
                    }
                }

                if isCurrentLocation, showsLastKnownLocation, !checkingLocation, let retryLocation {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(locationProblem)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(action: retryLocation) {
                            Label("現在地を再確認", systemImage: "location")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(inset, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("weather.retryLocation")
                    }
                    .font(.footnote)
                    .foregroundStyle(ink)
                }
                if isCached {
                    Text(isCurrentLocation ? LocalizedStringKey("この地点周辺の保存済みの天気") : "保存済みの天気")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(weather.isDay ? DaylightPalette.sky : .black.opacity(0.48), in: Capsule())
                }
                if isCached || textSize.isAccessibilitySize { stamp }
                if isCurrentLocation, !showsLastKnownLocation, let movedAt, recentMove == movedAt {
                    Text("\(placeName)の予報に切り替えました")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ZStack(alignment: .leading) {
                    // 展開時: 大きな気温
                    VStack(alignment: .leading, spacing: 2) {
                        if !textSize.isAccessibilitySize {
                            ViewThatFits(in: .horizontal) {
                                temperatureRow(high: summary.high, low: summary.low, comparison: comparison)
                                if let comparison {
                                    VStack(alignment: .leading, spacing: 3) {
                                        temperatureRow(high: summary.high, low: summary.low, comparison: nil)
                                        comparisonLabel(comparison)
                                    }
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    currentTemperature(maxSize: 76)
                                    weatherDetails(high: summary.high, low: summary.low, comparison: comparison)
                                }
                            }
                        } else {
                            currentTemperature(maxSize: 114)
                            weatherDetails(high: summary.high, low: summary.low, comparison: comparison)
                        }

                        if !summary.hasDailyForecast {
                            Text("今日の最高・最低気温は情報なし")
                                .font(.footnote)
                                .foregroundStyle(ink.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.center)
                                .padding(.top, 4)
                        }

                        if let voice {
                            Text(voice)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(ink)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 3)
                        }
                    }
                    .opacity(showsCompactWeather ? 0 : 1)
                    .scaleEffect(reduced ? 1 : 1 - collapseProgress * 0.12, anchor: .leading)

                    // 折りたたみ時: コンパクト表示
                    HStack(spacing: 8) {
                        Text(degrees(weather.temperature))
                        Text("|")
                            .foregroundStyle(ink.opacity(0.5))
                        Text(weather.currentLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.title3.weight(.medium))
                    .foregroundStyle(ink.opacity(0.95))
                    .opacity(showsCompactWeather ? 1 : 0)
                    .offset(y: reduced ? 0 : (1 - collapseProgress) * 12)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.accessibilityLabel(summary: summary.accessibilityLabel, voice: spokenDetails.isEmpty ? nil : spokenDetails, collapseProgress: collapseProgress))
                .accessibilityIdentifier("weather.header")
                rainPanel(rain, tint: weather.isDay ? inset : nil)
                    .padding(.top, 1)
                if live, let rainWindow {
                    let range = rainWindow.range(relativeTo: now)
                    Label {
                        Text("雨通知の対象　\(range)（降水確率\(rainWindow.probability)%）")
                    } icon: {
                        Image(systemName: "bell")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("weather.rainWindow")
                    if let changedAt = rainWindow.changedAt, recentChange == changedAt {
                        Text("最新の予報に合わせて、通知時刻を変更しました。")
                            .font(.footnote.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(ink)
                    }
                }
                overnightLow
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .task(id: movedAt) { await showBriefly(movedAt, in: $recentMove) }
            .task(id: rainWindow?.changedAt) { await showBriefly(rainWindow?.changedAt, in: $recentChange) }

            Group {
                if let dayScene {
                    WinterDayOrbView(scene: dayScene, dawnOpacity: dayScene.dawnOpacity(for: weather, at: weather.fetchedAt))
                        .foregroundStyle(ink)
                } else {
                    ForecastOrbScene(appearance: appearance, isWinter: seasonal.usesWinterScenery(for: weather),
                                     light: light, wind: WeatherParticles.horizontalDrift(speed: weather.windSpeed,
                                                                                        direction: weather.windDirection),
                                     intensity: weather.rainIntensity, rainOrSnow: weather.isRainOrSnow)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("予報の空玉、\(weather.currentLabel)、\(appearance.timeOfDay.skyLabel)"))
                        .accessibilityValue(sceneDescription(for: appearance))
                        .accessibilityIdentifier("weather.forecastOrb")
                }
            }
            .id(frameID)
            .transition(.opacity)
            .animation(reduced ? nil : .easeInOut(duration: 0.55), value: frameID)
        }
        .background {
            let paper = light.paper
            LinearGradient(colors: paper, startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay {
                    if !opaque {
                        EllipticalGradient(colors: [light.reflection.opacity(weather.isDay ? 0.12 : 0.09), .clear],
                                           center: .leading, endRadiusFraction: 0.72)
                    }
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
    }

    private func sceneDescription(for appearance: ForecastOrbAppearance) -> Text {
        switch appearance.artwork {
        case .panorama(.snowRiver): Text("川面に落ちる雪")
        case .panorama(.rainBridge): Text("雨に揺れる橋あかり")
        case .glass: Text(verbatim: "")
        }
    }

    private func currentTemperature(maxSize: CGFloat) -> some View {
        Text(degrees(weather.temperature))
            .font(.system(size: min(bigTempSize, maxSize), weight: .light, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText(value: weather.temperature))
            .animation(reduced ? nil : .easeOut(duration: 0.32), value: weather.temperature)
            .kerning(-2)
            // 巨大なフォントなので、レイアウト都合で「2...」のように
            // 省略されないよう明示的に1行・縮小許可にする
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(
                LinearGradient(
                    colors: [ink, ink.opacity(0.80)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
    }

    private func temperatureRow(high: String, low: String, comparison: String?) -> some View {
        HStack(spacing: 18) {
            currentTemperature(maxSize: 76)
            weatherDetails(high: high, low: low, comparison: comparison)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func comparisonLabel(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.footnote.weight(.semibold).monospacedDigit())
            .foregroundStyle(ink.opacity(0.88))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func weatherDetails(high: String, low: String, comparison: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                WeatherIconView(kind: weather.kind, isDay: weather.isDay, rainOrSnow: weather.isRainOrSnow)
                    .frame(width: 26, height: 26)
                    .padding(3)
                    .background(weather.isDay ? DaylightPalette.ink.opacity(0.72) : .clear, in: Circle())
                Text(weather.currentLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.title3.weight(.medium))
            .foregroundStyle(ink.opacity(0.92))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    Text("最高 \(high)")
                    Text("最低 \(low)")
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: 4) {
                    Text("最高 \(high)")
                    Text("最低 \(low)")
                }
            }
            .font(.callout.weight(.medium).monospacedDigit())
            .foregroundStyle(ink.opacity(0.85))
            if let comparison { comparisonLabel(comparison) }
        }
    }

    @ViewBuilder private var overnightLow: some View {
        if seasonal.isWinterHome,
           let zone = TimeZone(identifier: weather.timeZoneID),
           let low = OvernightLow.forecast(hours: weather.hours, now: now, timeZone: zone) {
            Text(low.label(now: now, timeZone: zone, units: units, locale: locale, stacked: textSize.isAccessibilitySize))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, textSize.isAccessibilitySize ? -8 : 0)
                .padding(.top, 3)
                .accessibilityIdentifier("weather.overnightLow")
        }
    }

    private var stamp: some View {
        WeatherDataTimeStamp(date: weather.fetchedAt, timeZone: weather.timeZone, isDay: weather.isDay)
            .monospacedDigit()
    }

    @ViewBuilder private func placeButton(tint: Color) -> some View {
        let label = placeLabel.background(tint, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        if let onChoosePlace {
            Button(action: onChoosePlace) { label }
                .buttonStyle(SkyPress())
                .accessibilityHint("地点を選ぶ")
                .accessibilityIdentifier("weather.choosePlace")
        } else {
            label.accessibilityHidden(true)
        }
    }

    private var ink: Color { weather.isDay ? DaylightPalette.ink : .white }

    private var rimLight: Color {
        weather.isDay ? Color(red: 1, green: 0.90, blue: 0.70) : Color(red: 0.74, green: 0.86, blue: 1)
    }

    private func rainPanel(_ rain: UmbrellaForecast, tint: Color?) -> some View {
        let layout = textSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            QuickRainSummary(weather: weather, forecast: rain, onShowHour: onShowHour, backgroundTint: tint)
            if let onOpenRadar {
                Button(action: onOpenRadar) {
                    Label("レーダー", systemImage: "dot.radiowaves.left.and.right")
                        .labelStyle(RadarLabelStyle(stacked: textSize < .xxLarge))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ink)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 52, maxWidth: textSize >= .xxLarge ? .infinity : nil, minHeight: 56)
                        .background(tint ?? Color(red: 0.065, green: 0.13, blue: 0.25),
                                    in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("雨雲レーダー")
                .accessibilityIdentifier("weather.quickRadar")
            }
        }
    }

    private struct RadarLabelStyle: LabelStyle {
        let stacked: Bool
        func makeBody(configuration: Configuration) -> some View {
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
            return layout {
                configuration.icon.font(.title3)
                configuration.title.fixedSize()
            }
        }
    }

    // ページに戻ったとき、以前の案内をもう一度表示しない。
    private func showBriefly(_ date: Date?, in state: Binding<Date?>) async {
        guard let date else { state.wrappedValue = nil; return }
        let remaining = 8 + date.timeIntervalSinceNow
        guard remaining > 0, remaining <= 8 else { state.wrappedValue = nil; return }
        state.wrappedValue = date
        do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
        if state.wrappedValue == date { state.wrappedValue = nil }
    }

    private var locationProblem: LocalizedStringKey {
        if morningAlertsPaused && rainAlertsPaused { return "現在地を確認するまで、雨通知と朝の傘予報をお休みします。" }
        if morningAlertsPaused { return "現在地を確認するまで、朝の傘予報をお休みします。" }
        return rainAlertsPaused ? "現在地がわからないため、雨通知を一時停止しています。" : "現在地を確認できませんでした。"
    }

    private var placeCaption: LocalizedStringKey {
        guard isCurrentLocation else { return "都市の予報" }
        if checkingLocation { return "現在地を確認中" }
        if showsLastKnownLocation { return "前回確認した地点" }
        guard let checked = locationCheckedAt, checked <= Date() else { return "現在地の予報" }
        let zone = weather.timeZone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let clock = checked.timeLabel(in: zone)
        let time = calendar.isDate(checked, inSameDayAs: now) ? clock : "\(checked.monthDayLabel(in: zone)) \(clock)"
        return "現在地 · \(time)確認"
    }

    private var placeLabel: some View {
        let caption = Text(placeCaption).font(.caption.weight(.medium))
        let name = Text(placeName).font(.headline.weight(.semibold))
        return Group {
            if textSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 1) {
                    caption
                    HStack(spacing: 6) {
                        name
                        Spacer(minLength: 0)
                        placeChevron
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 9) {
                    Image(systemName: isCurrentLocation ? "location.fill" : "mappin")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(weather.isDay ? DaylightPalette.accent : rimLight)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        caption
                        name
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    placeChevron
                }
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, textSize.isAccessibilitySize ? 8 : 11)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var placeChevron: some View {
        if onChoosePlace != nil {
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityHidden(true)
        }
    }
}
