import SwiftUI
import StoreKit

struct ContentView: View {
    private enum ActiveSheet: Hashable, Identifiable {
        case search
        case collection
        /// 「今日の空玉」カードから開いたコレクション。今日の玉の詳細(共有付き)を最初に見せる。
        case todayOrb
        case settings
        case commuteWidget
        case wallpaper
        case radar(SavedPlace)

        var id: Self { self }

        var isCollection: Bool { self == .collection || self == .todayOrb }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var budget = SkyMotionBudget()
    @Environment(\.requestReview) private var requestReview
    @AppStorage private var hasSeenOnboarding: Bool
    @State private var viewModel: WeatherViewModel
    private let orbStore: OrbStore
    private let isIsolatedPresentation: Bool
    private let isolatedDefaults: UserDefaults?
    private let commuteDefaults: UserDefaults?
    @State private var activeSheet: ActiveSheet?
    @State private var wasBackgrounded = false
    @State private var foregroundTask: Task<Void, Never>?
    /// 今日の空玉が記録された瞬間のお祝いトースト(通常の日)
    @State private var orbToast: OrbRecordResult?
    /// 節気・満月・連続記録の節目だけに出す、画面いっぱいのお祝い
    @State private var celebration: OrbRecordResult?
    @State private var orbCollectionOpenedAt: Date?
    @State private var forecastReading = ForecastReading()
    /// 依頼までの待機を識別し、次の操作が始まったら無効化する。
    @State private var reviewPromptToken: UUID?
    private let reviewPromptPolicy = ReviewPromptPolicy()
    /// 期間限定の季節演出。日付の変化に追随させ、子の画面へ環境値で渡す。
    @State private var seasonal = SeasonalContext.current()

    init() {
        _hasSeenOnboarding = AppStorage(wrappedValue: false, "hasSeenOnboarding")
        _viewModel = State(initialValue: WeatherViewModel())
        orbStore = .shared
        isIsolatedPresentation = false
        isolatedDefaults = nil
        commuteDefaults = UserDefaults(suiteName: SharedStore.appGroupID)
    }

    #if DEBUG
    init(qaViewModel: WeatherViewModel, orbStore: OrbStore) {
        let defaults = UserDefaults(suiteName: "soradama.presentation.qa.\(UUID().uuidString)")!
        _hasSeenOnboarding = AppStorage(wrappedValue: false, "hasSeenOnboarding", store: defaults)
        _viewModel = State(initialValue: qaViewModel)
        self.orbStore = orbStore
        isIsolatedPresentation = true
        isolatedDefaults = defaults
        commuteDefaults = defaults
    }
    #endif

    private var canRefreshOnForeground: Bool {
        #if DEBUG
        if isIsolatedPresentation { return viewModel.qaResolveLocation != nil }
        #endif
        return hasSeenOnboarding
    }

    private var showsMainScreen: Bool { hasSeenOnboarding || isIsolatedPresentation }

    /// 先読みされた隣のページや、更新失敗時に残っている前回の予報は対象外。
    private var forecastReviewPageID: String? {
        let id = viewModel.selectionID
        let now = Date()
        guard !isIsolatedPresentation, hasSeenOnboarding, scenePhase == .active,
              activeSheet == nil, celebration == nil,
              !viewModel.cachedBundleIDs.contains(id), !viewModel.loadingIDs.contains(id),
              viewModel.errors[id] == nil, !viewModel.refreshingLocation,
              let place = viewModel.pages.first(where: { $0.id == id }),
              !(place.isCurrentLocation && viewModel.showsLastKnownLocation),
              let weather = viewModel.backgroundBundle(at: now),
              now.timeIntervalSince(weather.fetchedAt) < 3600 else { return nil }
        var calendar = Calendar.current
        calendar.timeZone = weather.timeZone
        let hours = HourlyForecastCard.columnsForDisplay(weather.hours, now: now, calendar: calendar)
        return hours.contains(where: { $0.hasKnownDaylight && $0.temperature.isFinite }) ? id : nil
    }

    private func commuteHint(for place: SavedPlace) -> CommuteWidgetHint? {
        guard let commuteDefaults,
              place == viewModel.pages.first, place.id == viewModel.selectionID,
              !viewModel.needsPrimaryLocation, !viewModel.refreshingLocation,
              !viewModel.showsLastKnownLocation, viewModel.errors[place.id] == nil else { return nil }
        #if DEBUG
        if isIsolatedPresentation && !ProcessInfo.processInfo.arguments.contains("-SoradamaQAFree") { return nil }
        #endif
        return CommuteWidgetHint(defaults: commuteDefaults, isolated: isIsolatedPresentation) {
            activeSheet = .commuteWidget
        }
    }

    var body: some View {
        let forecastID = forecastReviewPageID
        ZStack {
            let background = viewModel.backgroundBundle
            WeatherSkyBackground(weather: background, winterHome: showsMainScreen && seasonal.isWinterHome,
                                 saved: viewModel.cachedBundleIDs.contains(viewModel.selectionID))
                // Fade just the sky on first load and page changes. The place,
                // timestamp and values always change together without a delay.
                .animation(permitsMotion ? .easeOut(duration: 0.46) : nil, value: background != nil)
                .animation(permitsMotion ? .easeInOut(duration: 0.4) : nil, value: viewModel.selectionID)

            if seasonal.isHalloween {
                HalloweenSkyGlow()
                    .transition(.opacity)
            }

            // 初回案内の背後にある操作をVoiceOverの移動先に残さない。
            // ViewModelは保持し、地点選択が完了したら同じ状態で画面を表示する。
            if showsMainScreen {
                TabView(selection: Bindable(viewModel).selectionID) {
                    ForEach(viewModel.pages) { place in
                        WeatherPageView(place: place, viewModel: viewModel, onOpenRadar: {
                            activeSheet = .radar(place)
                        }, onOpenCollection: {
                            Haptics.selection()
                            activeSheet = .todayOrb
                        }, onChoosePlace: { activeSheet = .search }, onForecastPosition: { position in
                            guard place.id == viewModel.selectionID else { return }
                            if position != .top { reviewPromptToken = nil }
                            guard place.id == forecastReviewPageID else { return }
                            if forecastReading.finished(at: position) {
                                scheduleReview(forecastID: place.id)
                            }
                        }, orbStore: orbStore, commuteHint: commuteHint(for: place))
                            .environment(\.skyMotionAllowed, permitsMotion && activeSheet == nil && celebration == nil &&
                                         viewModel.selectionID == place.id)
                            .tag(place.id)
                    }
                }
                // スクロール中も地名・時刻がボタンの下に入り込まない余白。
                .padding(.top, 54)
                .tabViewStyle(.page(indexDisplayMode: viewModel.pages.count > 1 ? .automatic : .never))
                .indexViewStyle(.page(backgroundDisplayMode: .never))

                topBar
            }

            if let toast = orbToast {
                orbToastView(toast)
            }

            if let celebration, let orb = orbStore.orb(for: Date()) {
                OrbCelebrationView(orb: orb, event: celebration) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { self.celebration = nil }
                    activeSheet = .collection
                }
                .transition(.opacity)
                .zIndex(20)
            }

            if !showsMainScreen {
                OnboardingView(viewModel: viewModel) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) {
                        hasSeenOnboarding = true
                    }
                    // 地点の確定時に初回読み込みも開始済み。通信中でも選択は失われない。
                }
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .sheet(item: $activeSheet, onDismiss: requestReviewAfterCollectionIfNeeded) { sheet in
            switch sheet {
            case .search:
                CitySearchView(viewModel: viewModel)
                    .presentationDetents([.large])
            case .collection, .todayOrb:
                OrbCollectionView(
                    initialSelectedOrb: sheet == .todayOrb ? orbStore.orb(for: Date()) : nil,
                    store: orbStore,
                    guideDefaults: isolatedDefaults,
                    isolatedUnits: isIsolatedPresentation ? viewModel.units : nil,
                    checksWidgetInstallation: !isIsolatedPresentation
                )
                    .onAppear {
                        orbCollectionOpenedAt = Date()
                        reviewPromptToken = nil
                    }
            case .settings:
                SettingsView(viewModel: viewModel, orbStore: orbStore,
                             reloadWidgets: !isIsolatedPresentation,
                             isIsolatedPresentation: isIsolatedPresentation,
                             commuteDefaults: commuteDefaults)
            case .commuteWidget:
                NavigationStack {
                    CommuteEditor(viewModel: viewModel, defaults: commuteDefaults, showsCloseButton: true)
                }
            case .radar(let place):
                RadarSheet(place: place, timeZone: viewModel.bundles[place.id]?.timeZone ?? .current,
                           isDay: viewModel.bundles[place.id]?.isDay == true)
            case .wallpaper:
                WeatherWallpaperSheet(viewModel: viewModel, orbStore: orbStore, close: { activeSheet = nil })
            }
        }
        .environment(\.skyMotionAllowed, permitsMotion)
        .environment(\.skyMotionLimited, budget.limited)
        .task(id: forecastID) {
            guard let forecastID else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if !Task.isCancelled, forecastID == forecastReviewPageID {
                reviewPromptPolicy.recordForecastView()
            }
        }
        .onChange(of: forecastID) { previous, _ in
            forecastReading = ForecastReading()
            if previous != nil { reviewPromptToken = nil }
        }
        .onChange(of: activeSheet) { _, sheet in
            if sheet != nil { reviewPromptToken = nil }
        }
        .onDisappear { reviewPromptToken = nil }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            budget = SkyMotionBudget()
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            budget = SkyMotionBudget()
        }
        .task {
            // 初回はオンボーディングの「はじめる」後に読み込む
            // (何の説明もなく位置情報ダイアログを出さないため)
            if hasSeenOnboarding && !isIsolatedPresentation {
                await viewModel.loadInitial()
            }
        }
        .onChange(of: viewModel.selectionID) { _, newID in
            reviewPromptToken = nil
            guard !isIsolatedPresentation else { return }
            Haptics.selection()
            Task { await viewModel.ensureLoaded(newID) }
        }
        .onChange(of: scenePhase) { _, phase in
            // 一晩置いて開き直したときなどに古い予報が残らないよう、
            // 前面復帰のたびに再取得を試みる(30分以内ならensureLoadedが弾く)
            if phase == .active {
                // バックグラウンド滞在時間は「コレクションを見た時間」に含めない。
                if activeSheet?.isCollection == true {
                    orbCollectionOpenedAt = Date()
                }
                // 初回の地点選択前に東京フォールバックを裏で取得・記録しない。
                if canRefreshOnForeground {
                    if wasBackgrounded {
                        foregroundTask = Task { await viewModel.refreshAfterBackground() }
                    } else if viewModel.primaryLocationMode != .currentLocation {
                        Task { await viewModel.ensureLoaded(viewModel.selectionID) }
                    }
                }
                wasBackgrounded = false
            } else {
                if phase == .background {
                    wasBackgrounded = true
                    foregroundTask?.cancel()
                }
                orbCollectionOpenedAt = nil
                reviewPromptToken = nil
            }
        }
        .onOpenURL { url in
            // 「今日の空玉」ウィジェットのタップでコレクションを直接開く
            if SoradamaURL.opensCollection(url) {
                activeSheet = .collection
            }
        }
        .environment(\.seasonalContext, seasonal)
        .seasonalClock($seasonal)
        .onChange(of: viewModel.lastOrbEvent) { _, event in
            guard let event else { return }
            Haptics.success()
            // 節気・満月・連続記録の節目は画面いっぱいのお祝い、それ以外はトースト。
            // 毎日派手に出すと特別さが薄れるので、ここで出し分ける
            let isSpecial = event.solarTerm != nil || event.isFullMoon || event.isMilestone
            if isSpecial {
                withAnimation(reduceMotion ? nil : .easeIn(duration: 0.3)) { celebration = event }
            } else {
                withAnimation(reduceMotion ? nil : .spring(duration: 0.5)) { orbToast = event }
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) {
                        if orbToast == event { orbToast = nil }
                    }
                }
            }
        }
    }

    /// コレクションを自分で開いて見終えた場合の依頼。
    private func requestReviewAfterCollectionIfNeeded() {
        guard !isIsolatedPresentation else { return }
        // 共通sheetのonDismissから呼ばれるため、検索・設定・壁紙を閉じただけなら
        // 評価候補を消費せず、その後にコレクションを見る機会を残す。
        guard let openedAt = orbCollectionOpenedAt else { return }
        orbCollectionOpenedAt = nil
        let viewedLongEnough = Date().timeIntervalSince(openedAt) >= 3
        guard viewedLongEnough else { return }
        scheduleReview()
    }

    private func scheduleReview(forecastID: String? = nil) {
        let token = UUID()
        reviewPromptToken = token
        Task { @MainActor in
            // ホームに戻った後、他の操作を続ける人の邪魔にならないよう少し待つ。
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard reviewPromptToken == token,
                  !isIsolatedPresentation,
                  scenePhase == .active,
                  hasSeenOnboarding,
                  activeSheet == nil,
                  celebration == nil else { return }
            reviewPromptToken = nil
            let todayOrb = orbStore.orb(for: Date())
            if let forecastID {
                guard forecastID == forecastReviewPageID,
                      reviewPromptPolicy.reserveAfterForecast(todayOrb: todayOrb) else { return }
            } else {
                guard reviewPromptPolicy.reserveIfEligible(todayOrb: todayOrb, streak: orbStore.streak) else { return }
            }
            requestReview()
        }
    }

    private var permitsMotion: Bool {
        scenePhase == .active && !reduceMotion && !budget.isPaused
    }

    private var toolbarInk: Color {
        Color(red: 0.046, green: 0.125, blue: 0.235).opacity(opaque ? 1 : 0.69)
    }

    private var topBar: some View {
        VStack {
            HStack {
                // iPadの互換表示では、先頭側にシステムのウインドウ操作が重なる。
                Spacer(minLength: 0)

                Button {
                    Haptics.selection()
                    activeSheet = .collection
                } label: {
                    ViewThatFits(in: .horizontal) {
                        if !dynamicTypeSize.isAccessibilitySize {
                            Label("空玉コレクション", systemImage: "calendar")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 13)
                                .fixedSize()
                        }
                        Image(systemName: "calendar")
                            .font(.title3)
                            .frame(width: 44)
                    }
                        .foregroundStyle(.white)
                        .frame(height: 44)
                        .background(toolbarInk, in: Capsule())
                        .overlay(alignment: .topTrailing) {
                            // 連続日数バッジ。数字が見えているだけで「途切れさせたくない」動機になる
                            let streak = orbStore.streak
                            if streak > 1 {
                                Text("\(streak)")
                                    .font(.system(.caption2, design: .rounded).weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Color(red: 1.0, green: 0.55, blue: 0.30),
                                        in: Capsule()
                                    )
                                    .offset(x: 6, y: -4)
                            }
                        }
                }
                .accessibilityLabel("空玉コレクションを開く。連続\(orbStore.streak)日")

                if viewModel.currentBundle != nil {
                    Button {
                        Haptics.selection()
                        activeSheet = .wallpaper
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(toolbarInk, in: Circle())
                    }
                    .accessibilityLabel("今日の空を壁紙として保存")
                }

                Button {
                    Haptics.selection()
                    activeSheet = .search
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(toolbarInk, in: Circle())
                }
                .accessibilityLabel("都市を検索")
                .accessibilityHint("現在地を設定することもできます")

                Button {
                    Haptics.selection()
                    activeSheet = .settings
                } label: {
                    Image(systemName: "gearshape")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(toolbarInk, in: Circle())
                }
                .accessibilityLabel("設定")
            }
            .buttonStyle(SkyPress())
            // 固定横並びの操作群だけはAX最大サイズで記号が重ならないよう上限を持たせる。
            // 各ボタンのVoiceOverラベルと44ptのタップ領域はそのまま維持する。
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, 16)
            Spacer()
        }
    }

    /// 今日の空玉が生まれた瞬間のお祝い表示。
    /// 玉ができたことに気づけるようにし、コレクションへの導線も兼ねる。
    private func orbToastView(_ event: OrbRecordResult) -> some View {
        VStack {
            Spacer()
            Button {
                orbToast = nil
                activeSheet = .collection
            } label: {
                HStack(spacing: 10) {
                    if let orb = orbStore.orb(for: Date()) {
                        OrbView(orb: orb, size: 34)
                            .seasonalOrbAccent(seasonal.decoration(for: orb), size: 34)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(toastTitle(event))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                        Text(event.streak > 1
                             ? String(localized: "\(event.streak)日連続で集めています")
                             : String(localized: "タップしてコレクションを見る"))
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(toolbarInk, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 30)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func toastTitle(_ event: OrbRecordResult) -> String {
        if event.isMilestone { return String(localized: "特別な空玉クリスタルが生まれました！") }
        if event.isNewKind { return String(localized: "新しい種類の空玉をずかんに追加！") }
        return String(localized: "今日の空玉ができました")
    }
}

/// 壁紙表示中に保存済み天気が期限切れになった場合も更新できる。
struct WeatherWallpaperSheet: View {
    let viewModel: WeatherViewModel
    var orbStore: OrbStore = .shared
    let close: () -> Void

    var body: some View {
        if let bundle = viewModel.currentBundle,
           let place = viewModel.pages.first(where: { $0.id == viewModel.selectionID }) {
            let today = orbStore.orb(for: Date())
            let showsOrb = TodayOrbCardPolicy.shouldShow(pageID: place.id,
                                                         primaryPageID: viewModel.pages.first?.id,
                                                         hasTodayOrb: today?.placeName == place.name)
            WallpaperExportView(placeName: place.name, weather: bundle, degrees: viewModel.degrees,
                                orb: showsOrb ? today : nil)
        } else {
            NavigationStack {
                ErrorStateView(message: String(localized: "更新して最新の天気を確認してください。"),
                               isLoading: viewModel.loadingIDs.contains(viewModel.selectionID)) {
                    Task { await viewModel.ensureLoaded(viewModel.selectionID, force: true) }
                }
                .background(Color(red: 0.12, green: 0.15, blue: 0.25))
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("閉じる", action: close) } }
            }
        }
    }
}

/// 本体と隔離QAで同じ天気背景を使用する。
struct WeatherSkyBackground: View {
    let weather: WeatherBundle?
    var winterHome = false

    var saved = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        if let weather {
            TimelineView(.everyMinute) { frame in
                WinterSky(weather: weather, at: saved ? weather.fetchedAt : frame.date, winter: winterHome)
                    .animation(reduced ? nil : .easeInOut(duration: 0.65), value: weather.kind)
                    .animation(reduced ? nil : .easeInOut(duration: 0.65), value: weather.fetchedAt)
            }
            .ignoresSafeArea()
        } else {
            // 天気がないときに晴れや昼の背景を推測しない。
            LinearGradient(colors: [Color(red: 0.12, green: 0.15, blue: 0.25),
                                    Color(red: 0.22, green: 0.25, blue: 0.34)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }
}

#Preview {
    ContentView()
}
