import SwiftUI

/// 1つの地点の天気を表示するページ(スワイプページングの1枚)
struct WeatherPageView: View {
    let place: SavedPlace
    let viewModel: WeatherViewModel
    let onOpenCollection: () -> Void
    let onChoosePlace: (() -> Void)?
    let onOpenRadar: () -> Void
    let onForecastPosition: (ForecastReading.Position) -> Void
    private let orbStore: OrbStore
    private let commuteHint: CommuteWidgetHint?

    @State private var hourlyFocus: HourlyForecastCard.FocusRequest?
    /// 最初の1回は説明を厚くし、価値が伝わった後は天気情報を押し下げない高さにする。
    @AppStorage("soradama.todayOrbCard.hasOpened") private var hasOpenedTodayOrbCard = false
    @State private var cacheExpiryRevision = 0
    @State private var clockChangeRevision = 0

    @Environment(\.locale) private var locale
    @Environment(\.seasonalContext) private var seasonal
    @Environment(\.scenePhase) private var scenePhase

    init(
        place: SavedPlace,
        viewModel: WeatherViewModel,
        onOpenRadar: @escaping () -> Void,
        onOpenCollection: @escaping () -> Void = {},
        onChoosePlace: (() -> Void)? = nil,
        onForecastPosition: @escaping (ForecastReading.Position) -> Void = { _ in },
        orbStore: OrbStore = .shared,
        commuteHint: CommuteWidgetHint? = nil
    ) {
        self.place = place
        self.viewModel = viewModel
        self.onChoosePlace = onChoosePlace
        self.onOpenRadar = onOpenRadar
        self.onOpenCollection = onOpenCollection
        self.onForecastPosition = onForecastPosition
        self.orbStore = orbStore
        self.commuteHint = commuteHint
    }

    var body: some View {
        let _ = cacheExpiryRevision
        Group {
            if let weather = viewModel.bundles[place.id] {
                let expiry = viewModel.cachedWeatherDeadlines[place.id] ?? weather.displayDeadline
                let now = Date()
                let savedAt = viewModel.cachedWeatherSavedAt[place.id]
                let availableAt = max(savedAt ?? .distantPast,
                                      weather.fetchedAt.addingTimeInterval(-WeatherService.maximumFutureOffset))
                let timeMismatch = !WeatherService.hasAcceptableCurrentTime(weather.fetchedAt, relativeTo: now)
                    || (savedAt.map { $0 > now } ?? false)
                Group {
                    if weather.canDisplay(at: now, deadline: expiry, savedAt: savedAt) {
                        content(weather)
                    } else {
                        let expiryTitle = viewModel.cachedBundleIDs.contains(place.id)
                            ? String(localized: "保存済みの天気の表示期限が切れました")
                            : String(localized: "天気の表示期限が切れました")
                        ErrorStateView(
                            message: timeMismatch
                                ? WeatherServiceError.currentTimeMismatch.soradamaMessage
                                : String(localized: "更新して最新の天気を確認してください。"),
                            isLoading: viewModel.loadingIDs.contains(place.id),
                            placeName: place.name,
                            retryTitle: retryTitle,
                            title: timeMismatch
                                ? String(localized: "天気の時刻を確認してください")
                                : expiryTitle
                        ) {
                            retryWeather()
                        }
                    }
                }
                .task(id: CacheDisplaySchedule(availableAt: availableAt, expiry: expiry, clockRevision: clockChangeRevision)) {
                    // Keep the future-offset comparison on the safe side of
                    // floating-point rounding at the exact boundary.
                    for boundary in [availableAt.addingTimeInterval(0.01), expiry].sorted() {
                        guard boundary > now else { continue }
                        while boundary > Date() && !Task.isCancelled {
                            do { try await Task.sleep(for: .seconds(boundary.timeIntervalSinceNow)) }
                            catch { return }
                        }
                        guard !Task.isCancelled else { return }
                        cacheExpiryRevision += 1
                        viewModel.refreshCachedDisplay()
                    }
                }
            } else if let message = viewModel.errors[place.id] {
                if viewModel.needsPrimaryLocation && place.id == viewModel.pages.first?.id {
                    MissingLocationErrorView(message: message, viewModel: viewModel)
                } else {
                    ErrorStateView(message: message, isLoading: viewModel.loadingIDs.contains(place.id),
                                   placeName: place.name, retryTitle: retryTitle) {
                        retryWeather()
                    }
                }
            } else {
                LoadingStateView()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                clockChangeRevision += 1
                cacheExpiryRevision += 1
                viewModel.refreshCachedDisplay()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in
            clockChangeRevision += 1
            cacheExpiryRevision += 1
            viewModel.refreshCachedDisplay()
        }
    }

    private var retryTitle: String {
        place.isCurrentLocation && viewModel.showsLastKnownLocation
            ? String(localized: "現在地を再確認") : String(localized: "再試行")
    }

    private func retryWeather() {
        Task {
            if place.isCurrentLocation && viewModel.showsLastKnownLocation {
                await viewModel.pullToRefresh(place.id)
            } else {
                await viewModel.ensureLoaded(place.id, force: true)
            }
        }
    }

    private func content(_ weather: WeatherBundle) -> some View {
        ScrollViewReader { reader in
            forecastScrollView(weather, reader: reader)
        }
    }

    private func forecastScrollView(_ weather: WeatherBundle, reader: ScrollViewProxy) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                TimelineView(.everyMinute) { context in
                    CollapsingWeatherHeader { collapseProgress in
                        CurrentHeaderView(
                            units: viewModel.units,
                            placeName: place.name,
                            isCurrentLocation: place.isCurrentLocation,
                            weather: weather,
                            degrees: viewModel.degrees,
                            collapseProgress: collapseProgress,
                            now: context.date,
                            isCached: viewModel.cachedBundleIDs.contains(place.id),
                            showsLastKnownLocation: viewModel.showsLastKnownLocation,
                            checkingLocation: viewModel.refreshingLocation,
                            locationCheckedAt: viewModel.locationCheckedAt,
                            movedAt: viewModel.movedAt,
                            retryLocation: { Task { await viewModel.pullToRefresh(place.id) } },
                            rainAlertsPaused: viewModel.rainAlertsEnabled && viewModel.rainPlan.paused,
                            morningAlertsPaused: viewModel.morningAlertsEnabled && viewModel.rainPlan.paused,
                            rainWindow: viewModel.rainWindow(for: place.id, now: context.date),
                            onChoosePlace: onChoosePlace,
                            onOpenRadar: RadarService.isCovered(latitude: place.latitude, longitude: place.longitude)
                                ? onOpenRadar : nil,
                            onShowHour: { date in
                                hourlyFocus = .init(date: date)
                                reader.scrollTo(HourlyForecastCard.ScrollTarget.columns, anchor: .center)
                            }
                        )
                    }
                }
                .padding(.top, 14)

                if let message = viewModel.errors[place.id] {
                    OfflineBanner(
                        fetchedAt: weather.fetchedAt,
                        timeZone: weather.timeZone,
                        message: message,
                        isLoading: viewModel.loadingIDs.contains(place.id)
                    ) {
                        retryWeather()
                    }
                    .padding(.horizontal, 16)
                }

                Group {
                    // 傘の案内に続けて、選択地点の時間別予報を見せる。
                    // 今日の空玉は記録時の天気なので、予報の後に分けて置く。
                    TimelineView(.everyMinute) { context in
                        hourlyForecast(weather, now: context.date, reader: reader)
                    }

                    // Keep the orb, waiting message and recording hint on the same device day.
                    TimelineView(OrbDayTimelineSchedule()) { context in
                        if let pending = viewModel.orbWaiting {
                            if let waiting = pending.visible(
                                pageID: place.id,
                                primaryPlaceID: viewModel.pages.first?.id,
                                now: context.date,
                                hasTodayOrb: orbStore.orb(for: context.date) != nil
                            ) {
                                OrbWaitingCard(presentation: waiting)
                            }
                        }
                        if let orb = orbStore.orb(for: context.date),
                           TodayOrbCardPolicy.shouldShow(
                               pageID: place.id,
                               primaryPageID: viewModel.pages.first?.id,
                               hasTodayOrb: true
                           ) {
                            Group {
                                if seasonal.winterOrbScene(for: weather) != nil {
                                    todayOrbLink
                                } else {
                                    TodayOrbCard(
                                        orb: orb,
                                        streak: orbStore.streak(at: context.date),
                                        recordedCount: orbStore.orbs.count,
                                        isExpanded: !hasOpenedTodayOrbCard,
                                        isDay: weather.isDay,
                                        decoration: seasonal.decoration(for: orb)
                                    ) {
                                        hasOpenedTodayOrbCard = true
                                        onOpenCollection()
                                    }
                                }
                            }
                        } else if let event = seasonal.event,
                                  place.id == viewModel.pages.first?.id,
                                  viewModel.orbWaiting?.visible(
                                      pageID: place.id,
                                      primaryPlaceID: viewModel.pages.first?.id,
                                      now: context.date,
                                      hasTodayOrb: orbStore.orb(for: context.date) != nil
                                  ) == nil,
                                  !viewModel.loadingIDs.contains(place.id) {
                            // 期間中でも、今日の玉が無い(通信失敗・保存済みの天気だけ)日は
                            // 記録済みと見せず、記録される条件と取り直し方だけを案内する。
                            SeasonalRecordHint(event: event)
                        }
                    }

                    // 気象庁の高解像度レーダーは日本周辺限定。
                    if RadarService.isCovered(latitude: place.latitude, longitude: place.longitude) {
                        RadarCardButton(action: onOpenRadar)
                    } else {
                        GlassCard(title: "雨雲レーダー", systemImage: "cloud.rain") {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("この地域の雨雲レーダーはありません")
                                    .font(.callout.weight(.medium))
                                Text("雨雲レーダーは気象庁のデータを使っているため、\n日本とその周辺だけに対応しています")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityIdentifier("weather.radar.unavailable")
                    }

                    TimelineView(.everyMinute) { context in
                        DailyForecastCard(
                            weather: weather, degrees: viewModel.degrees, now: context.date,
                            isCached: viewModel.cachedBundleIDs.contains(place.id),
                            showsLastKnownLocation: place.isCurrentLocation && viewModel.showsLastKnownLocation,
                            // Large text can reflow the cards behind the sheet. Reveal only what moved offscreen.
                            restoreRow: { target in reader.scrollTo(target) }
                        )
                    }

                    TimelineView(.everyMinute) { context in
                        DetailsGrid(weather: weather, degrees: viewModel.degrees, units: viewModel.units, now: context.date)
                    }

                    TimelineView(.everyMinute) { context in
                        TemperatureChartCard(weather: weather, units: viewModel.units, now: context.date)
                    }

                    VStack(spacing: 3) {
                        Text("天気の対象日時: \(OfflineBanner.fetchedAtLabel(weather.fetchedAt, timeZone: weather.timeZone, locale: locale))")
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("weather.footer.dataTimeStamp")
                        WeatherAttributionFooter()
                            .foregroundStyle(Color(red: 0.72, green: 0.86, blue: 1.0))
                            .tint(Color(red: 0.72, green: 0.86, blue: 1.0))
                        if RadarService.isCovered(latitude: place.latitude, longitude: place.longitude) {
                            Link(destination: DataAttribution.jmaRadar) {
                                Text("雨雲レーダー: 気象庁")
                                    // 文字だけだと高さ 13pt で押しにくい
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .tint(Color(red: 0.72, green: 0.86, blue: 1.0))
                        }
                    }
                    .font(.caption2)
                    // 明るい空でも出典と取得日時を読みやすくする。
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.70), in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 30)
            .coordinateSpace(name: "forecastContent")
        }
        .accessibilityIdentifier("weather.content")
        .coordinateSpace(name: "weatherScroll")
        .refreshable {
            Haptics.soft()
            await viewModel.pullToRefresh(place.id)
        }
        .onChange(of: place) { _, _ in hourlyFocus = nil }
        .onDisappear { hourlyFocus = nil }
    }

    @ViewBuilder private func hourlyForecast(_ weather: WeatherBundle, now: Date, reader: ScrollViewProxy) -> some View {
        let live = !viewModel.cachedBundleIDs.contains(place.id) && !(place.isCurrentLocation && viewModel.showsLastKnownLocation)
        let outlook = OutingForecast(weather: weather, now: now, live: live)
        let invalidRequest: HourlyForecastCard.FocusRequest? = hourlyFocus.flatMap { request in
            if request.isOuting {
                return outlook?.stops.contains { $0.forecast?.date == request.date } == true ? nil : request
            }
            let target = UmbrellaForecast(weather: weather, now: now, live: live).linkedHour(in: weather)
            return target == request.date ? nil : request
        }
        if let outlook {
            VStack(spacing: 0) {
                OutingForecastView(outlook: outlook, units: viewModel.units, current: weather.temperature) { date in
                    hourlyFocus = .init(date: date, isOuting: true)
                    reader.scrollTo(HourlyForecastCard.ScrollTarget.columns, anchor: .center)
                }
                if outlook.commuteStops != nil { commuteHint }
            }
        }
        HourlyForecastCard(weather: weather, degrees: viewModel.degrees, now: now,
                                  focusRequest: invalidRequest == nil ? hourlyFocus : nil, live: live)
            // 先頭で偶然見えているだけの時間列や、通り過ぎたカードは数えない。
            // スクロール量そのものは状態にせず、区間が変わった時だけ通知する。
            .onGeometryChange(for: ForecastReading.Position.self) { proxy in
                let offset = proxy.frame(in: .named("forecastContent")).minY
                    - proxy.frame(in: .named("weatherScroll")).minY
                if offset <= 8 { return .top }
                guard offset >= 100, let viewport = proxy.bounds(of: .scrollView(axis: .vertical)) else { return .other }
                let visible = viewport.intersection(CGRect(origin: .zero, size: proxy.size))
                return visible.height >= min(viewport.height, proxy.size.height) * 0.6 ? .hourly : .other
            } action: { position in
                onForecastPosition(position)
            }
            .onChange(of: invalidRequest, initial: true) { _, invalid in
                // 元の予報に戻っても、以前の選択を復活させない。
                if let invalid, hourlyFocus == invalid { hourlyFocus = nil }
            }
    }

    private var todayOrbLink: some View {
        Button(action: onOpenCollection) {
            HStack(spacing: 12) {
                Text("今日の空玉を見る")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(DaylightPalette.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(DaylightPalette.glass, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(SkyPress())
        .accessibilityHint("今日の空玉を開きます。共有もできます")
        .accessibilityIdentifier("weather.todayOrb")
    }
}

private struct CacheDisplaySchedule: Hashable {
    let availableAt: Date
    let expiry: Date
    let clockRevision: Int
}

// MARK: - 今日の空玉

/// 天気の確認画面にも「空を集める」という空玉ならではの価値を残すカード。
/// 初回だけ少し詳しく伝え、開いた後はコンパクトにして予報の閲覧を妨げない。
struct TodayOrbCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let orb: DailyOrb
    let streak: Int
    let recordedCount: Int
    let isExpanded: Bool
    var isDay = false
    /// 開催中の今日の玉だけ、その行事。期間の一言と控えめな光を添える。
    var decoration: SeasonalEvent? = nil
    let action: () -> Void

    /// 保存形式や空玉の生成規則は変えず、現在の実況との違いを伝える。
    static var forecastExplanation: String {
        String(localized: "予報の記録です。今の天気と異なることがあります。")
    }

    static func recordedTimeLabel(_ timeOfDay: TimeOfDay) -> String {
        String(localized: "記録時の時間帯：\(timeOfDay.label)")
    }

    private var usesDaylight: Bool { isDay && decoration == nil }
    private var ink: Color { usesDaylight ? DaylightPalette.ink : .white }

    var body: some View {
        Button(action: action) {
            HStack(
                alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center,
                spacing: 14
            ) {
                VStack(alignment: .leading, spacing: isExpanded ? 5 : 3) {
                    Text("今日の空玉")
                        .font(isExpanded ? .headline : .subheadline.weight(.semibold))
                        .foregroundStyle(ink)

                    skyDescriptionLayout {
                        Text(orb.kind.label)
                        if !dynamicTypeSize.isAccessibilitySize {
                            Text(verbatim: "·")
                                .accessibilityHidden(true)
                        }
                        Text(Self.recordedTimeLabel(orb.timeOfDay))
                    }
                    .font(.caption)
                    .foregroundStyle(ink.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)

                    Text(Self.forecastExplanation)
                        .font(.caption)
                        .foregroundStyle(ink.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("weather.todayOrb.forecastExplanation")

                    Text(TodayOrbCardPolicy.progressMessage(
                        totalOrbCount: recordedCount,
                        streak: streak
                    ))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(usesDaylight ? DaylightPalette.accent : Color(red: 0.72, green: 0.86, blue: 1.0))
                        .fixedSize(horizontal: false, vertical: true)

                    if let decoration {
                        Text(decoration.cardLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(decoration.textColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if isExpanded {
                        Label("タップして今日の空玉を見る・共有する", systemImage: "square.and.arrow.up")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(ink.opacity(0.82))
                            .padding(.top, 2)
                    }
                }

                Spacer(minLength: 6)

                if !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ink.opacity(0.55))
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(isExpanded ? 16 : 13)
            .background(
                decoration?.cardBackground
                    ?? LinearGradient(
                        colors: usesDaylight ? [.white, DaylightPalette.sky] : [
                            Color(red: 0.18, green: 0.20, blue: 0.42).opacity(0.92),
                            Color(red: 0.12, green: 0.16, blue: 0.34).opacity(0.92),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        decoration?.cardStroke ?? Color.white.opacity(0.15),
                        lineWidth: decoration == nil ? 0.8 : 1
                    )
            }
            // plainスタイルでも、文字の間や余白を含むカード全体を押せるようにする。
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(SkyPress())
        .accessibilityElement(children: .combine)
        .accessibilityHint("今日の空玉を開きます。共有もできます")
        .accessibilityIdentifier("weather.todayOrb")
    }

    private var skyDescriptionLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 5))
    }

}

/// Keep scroll updates inside the header. The chart and all ten days need
/// no new forecasts or layout passes when the user scrolls by another point.
private struct CollapsingWeatherHeader: View {
    @Environment(\.dynamicTypeSize) private var type
    @State private var fold = 0.0
    let header: (Double) -> CurrentHeaderView

    var body: some View {
        let expanded = type.isAccessibilitySize
        header(expanded ? 0 : fold)
            .onGeometryChange(for: Double.self) { proxy in
                guard !expanded else { return 0 }
                let y = proxy.frame(in: .named("weatherScroll")).minY
                return Double((14 - y) / 140).clamped(to: 0...1)
            } action: { fold = $0 }
    }
}

// MARK: - 保存済みの天気と再試行

/// データに付いた時刻を表示する。通信完了時刻や観測時刻とは断定しない。
struct WeatherDataTimeStamp: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var textSize
    let date: Date
    let timeZone: TimeZone
    var isDay = false
    var besidePlace = false

    var body: some View {
        let value = OfflineBanner.fetchedAtLabel(date, timeZone: timeZone, locale: locale)
        let label = Text("天気の対象日時: \(value)")
        return Group {
            if textSize.isAccessibilitySize {
                let day = date.formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: locale, timeZone: timeZone))
                let clock = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
                Text("天気の日時\n\(day)\n\(clock)")
                    .accessibilityLabel(label)
            } else if besidePlace {
                Text("天気の対象日時\n\(value)")
                    .fontWeight(.medium)
                    .lineSpacing(3)
                    .accessibilityLabel(label)
            } else {
                label
            }
        }
        .font(.caption)
        .foregroundStyle(isDay ? DaylightPalette.ink : .white)
        .multilineTextAlignment(besidePlace ? .trailing : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: besidePlace ? .trailing : .leading)
        .accessibilityIdentifier("weather.dataTimeStamp")
    }
}

struct OfflineBanner: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let fetchedAt: Date
    let timeZone: TimeZone
    let message: String
    let isLoading: Bool
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        Text("天気を更新できませんでした")
                    } else {
                        Label("天気を更新できませんでした", systemImage: "exclamationmark.circle")
                    }
                }
                .font(.callout.weight(.semibold))
                Text("保存済みの天気を表示しています")
                    .font(.callout)
                Text("天気の対象日時: \(Self.fetchedAtLabel(fetchedAt, timeZone: timeZone, locale: locale))")
                    .font(.caption)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.white)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)

            WeatherRetryButton(isLoading: isLoading, retry: retry)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(red: 0.22, green: 0.16, blue: 0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.4), lineWidth: 0.8)
        }
        .accessibilityIdentifier("weather.savedDataNotice")
    }

    /// 日をまたぐ保存済みの天気も区別できるよう、データの時刻を地点の日時で示す。
    nonisolated static func fetchedAtLabel(_ date: Date, timeZone: TimeZone, locale: Locale) -> String {
        ForecastTimeLabels.dateTime(date, in: timeZone, locale: locale)
    }
}

private struct WeatherRetryButton: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let isLoading: Bool
    var title: String = String(localized: "再試行")
    let retry: () -> Void

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))

        Button(action: retry) {
            layout {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                        .accessibilityHidden(true)
                }
                Text(isLoading ? String(localized: "取得中…") : title)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 12 : 2)
            .background(Color(red: 0.30, green: 0.27, blue: 0.27), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .accessibilityIdentifier("weather.retry")
    }
}

// MARK: - 雨雲レーダーへの導線カード

struct RadarCardButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlassCard(title: "雨雲レーダー", systemImage: "cloud.rain") {
                HStack {
                    Text("周辺の雨雲の動きと1時間先の予測を見る")
                        .font(.callout)
                        .foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("雨雲レーダーを開く")
    }
}

// MARK: - ローディング / エラー状態

struct LoadingStateView: View {
    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
                .tint(.white)
                .accessibilityHidden(true)
            Text("天気を取得しています…")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.85))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Keeps the location request in flight until it finishes, avoiding duplicate requests.
struct MissingLocationErrorView: View {
    let message: String
    let viewModel: WeatherViewModel
    @State private var isLocating = false

    var body: some View {
        ErrorStateView(
            message: [viewModel.locationSelectionError, message].compactMap { $0 }.joined(separator: "\n"),
            isLoading: isLocating,
            retryTitle: String(localized: "現在地を使う")
        ) {
            guard !isLocating else { return }
            isLocating = true
            Task {
                defer { isLocating = false }
                _ = await viewModel.useCurrentLocation()
            }
        }
    }
}

struct ErrorStateView: View {
    let message: String
    let isLoading: Bool
    var placeName: String?
    var retryTitle: String = String(localized: "再試行")
    var title: String = String(localized: "天気を取得できませんでした")
    let retry: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(.largeTitle))
                        .imageScale(.large)
                        .foregroundStyle(.white.opacity(0.9))
                        .accessibilityHidden(true)
                    if let placeName {
                        Text(verbatim: placeName)
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.85))
                    WeatherRetryButton(isLoading: isLoading, title: retryTitle, retry: retry)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 32)
                // 上部のコレクション・検索・設定ボタンに長文が重ならない余白。
                .padding(.top, 72)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
        .accessibilityIdentifier("weather.errorState")
    }
}
