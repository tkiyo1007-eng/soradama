import SwiftUI
import WidgetKit

/// 「今日の空玉」Widget の案内を、必要な利用者に一度だけ出すための判定。
/// WidgetKit の取得に失敗した場合は、設置済みの利用者へ誤って案内しないよう表示を見送る。
enum TodayOrbWidgetDiscovery {
    static let widgetKind = "TodayOrbWidget"
    static let dismissedKey = "soradama.todayOrbWidgetGuide.dismissed"

    static func shouldShow(
        hasOrb: Bool,
        installationState: Bool?,
        isDismissed: Bool
    ) -> Bool {
        hasOrb && installationState == false && !isDismissed
    }

    /// WidgetKitへの確認が重なったとき、最後に始めた確認結果だけを画面へ反映する。
    static func isCurrent(resultGeneration: Int, currentGeneration: Int) -> Bool {
        resultGeneration == currentGeneration
    }

    static func installationState() async -> Bool? {
        await withCheckedContinuation { continuation in
            WidgetCenter.shared.getCurrentConfigurations { result in
                switch result {
                case .success(let widgets):
                    continuation.resume(returning: widgets.contains { $0.kind == widgetKind })
                case .failure:
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

/// 端末の週の開始曜日に合わせて、月表示用の日付と先頭の空欄を組み立てる。
enum OrbCalendarLayout {
    static func monthDays(for displayedMonth: Date, calendar: Calendar) -> [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: displayedMonth),
              let dayCount = calendar.range(of: .day, in: .month, for: displayedMonth)?.count else {
            return []
        }

        let weekdayOfFirstDay = calendar.component(.weekday, from: interval.start)
        let leadingEmptyDays = (weekdayOfFirstDay - calendar.firstWeekday + 7) % 7
        var days: [Date?] = Array(repeating: nil, count: leadingEmptyDays)
        for offset in 0..<dayCount {
            days.append(calendar.date(byAdding: .day, value: offset, to: interval.start))
        }
        return days
    }

    /// 記録日は予報地点ではなく端末の暦で決まる。月初も前月末を探し、欠けた日を別の日で埋めない。
    static func recentPair(
        for displayedMonth: Date, now: Date, calendar: Calendar, orbs: [String: DailyOrb]
    ) -> (yesterday: DailyOrb, today: DailyOrb)? {
        guard calendar.isDate(displayedMonth, equalTo: now, toGranularity: .month),
              let previous = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) else {
            return nil
        }
        // DailyOrb.key と同じグレゴリオ暦のキーを、月の判定と同じタイムゾーンで求める。
        let todayKey = SeasonalEvent.dayKey(for: now, calendar: calendar)
        let previousKey = SeasonalEvent.dayKey(for: previous, calendar: calendar)
        guard let today = orbs[todayKey], today.dateKey == todayKey,
              let yesterday = orbs[previousKey], yesterday.dateKey == previousKey else { return nil }
        return (yesterday, today)
    }
}

/// 詳細の共有画像を作り直す条件。別の日の玉に切り替えたときに加え、
/// 開いたまま日付が変わる・前面復帰で期間が終わるなど季節の飾りの有無が変わったときも作り直し、
/// 画面の見た目と共有される画像を一致させる。
struct OrbShareImageKey: Hashable {
    let dateKey: String
    let decoration: SeasonalEvent?
    let novemberAccent: Bool
    let localeID: String
    let textSize: DynamicTypeSize

    init(orb: DailyOrb, seasonal: SeasonalContext, locale: Locale = .current, textSize: DynamicTypeSize = .large) {
        dateKey = orb.dateKey
        decoration = seasonal.decoration(for: orb)
        novemberAccent = seasonal.isNovemberAccent
        localeID = locale.identifier
        self.textSize = textSize
    }
}

// MARK: - 空玉コレクション画面

struct OrbCollectionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.seasonalContext) private var seasonal
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @AppStorage private var isWidgetGuideDismissed: Bool
    @State private var displayedMonth = Date()
    @State private var selectedOrb: DailyOrb?
    /// ImageRenderer は重いので、body評価のたびに実行せず月が変わったときだけ作り直す
    @State private var monthShareImage: Image?
    /// 詳細モーダルで開いている玉の共有画像(玉を選び直したら作り直す)
    @State private var orbShareImage: Image?
    /// ずかんでタップされたマス
    @State private var selectedVariant: SkyVariant?
    /// 月の振り返りカードを開いているか
    @State private var showMonthSummary = false
    /// 「今日の空玉」Widget の設置状態。nil は確認前または確認失敗。
    @State private var todayOrbWidgetInstalled: Bool?
    @State private var widgetInstallationCheckGeneration = 0
    @State private var showWidgetGuide = false

    private let store: OrbStore
    private let isolatedUnits: UnitSystem?
    private let checksWidgetInstallation: Bool

    /// `initialSelectedOrb` を渡すと、その玉の詳細(共有ボタン付き)を開いた状態で表示する。
    /// 天気画面の「今日の空玉」から、記録した玉を見て共有するまでを1タップにするため。
    init(initialSelectedOrb: DailyOrb? = nil, store: OrbStore = .shared,
         guideDefaults: UserDefaults? = nil, isolatedUnits: UnitSystem? = nil,
         checksWidgetInstallation: Bool = true, initialMonth: Date = .now) {
        _selectedOrb = State(initialValue: initialSelectedOrb)
        _displayedMonth = State(initialValue: initialMonth)
        _isWidgetGuideDismissed = AppStorage(wrappedValue: false, TodayOrbWidgetDiscovery.dismissedKey, store: guideDefaults)
        self.store = store
        self.isolatedUnits = isolatedUnits
        self.checksWidgetInstallation = checksWidgetInstallation
    }

    /// 設定で選ばれた気温の単位(摂氏/華氏)に合わせて表示する
    private func degrees(_ celsius: Double) -> String {
        (isolatedUnits ?? SharedStore.units()).degrees(celsius)
    }

    static func percentageText(_ value: Double?, locale: Locale = .current) -> String {
        guard let value, value.isFinite, (0...100).contains(value) else {
            return String(localized: "情報なし", locale: locale)
        }
        return value.rounded().formatted(.percent.scale(1).locale(locale))
    }

    private var calendar: Calendar { .current }

    private static let monthTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        // 書式ごとロケールに委ねる(日本語 "2026年8月" / 英語 "August 2026")
        formatter.setLocalizedDateFormatFromTemplate("yMMMM")
        return formatter
    }()

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [DaylightPalette.sky, DaylightPalette.mist],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView {
                    let showsGuideFirst = OrbRecordingGuidePresentation(orbCount: store.orbs.count) != .established
                    VStack(spacing: 18) {
                        if showsGuideFirst { recordingGuide }
                        monthCalendar
                        if let pair = OrbCalendarLayout.recentPair(
                            for: displayedMonth, now: .now, calendar: calendar, orbs: store.orbs
                        ) {
                            recentOrbs(yesterday: pair.yesterday, today: pair.today)
                        }
                        if !showsGuideFirst { recordingGuide }
                        statsRow
                        if TodayOrbWidgetDiscovery.shouldShow(
                            hasOrb: !store.orbs.isEmpty,
                            installationState: todayOrbWidgetInstalled,
                            isDismissed: isWidgetGuideDismissed
                        ) {
                            widgetDiscoveryCard
                        }
                        zukanSection
                            .padding(.top, 20)
                        WeatherAttributionFooter()
                            .tint(DaylightPalette.accent)
                    }
                    .padding(16)
                }
                .accessibilityIdentifier("orb.collection.content")
            }
            .navigationTitle("空玉コレクション")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DaylightPalette.sky, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    shareButton
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                        .foregroundStyle(DaylightPalette.ink)
                        .accessibilityIdentifier("orb.collection.close")
                }
            }
            .overlay {
                if let orb = selectedOrb {
                    orbDetail(orb)
                } else if let variant = selectedVariant {
                    variantDetail(variant)
                }
            }
            .sheet(isPresented: $showMonthSummary) {
                if let summary = store.summary(forMonthOf: displayedMonth) {
                    MonthSummaryView(summary: summary, orbs: store.orbs(inMonthOf: displayedMonth), isolatedUnits: isolatedUnits)
                }
            }
        }
        .sheet(isPresented: $showWidgetGuide) {
            NavigationStack {
                WidgetGuideView(showsCloseButton: true)
            }
        }
        .task {
            await refreshWidgetInstallationState()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !isWidgetGuideDismissed else { return }
            Task { await refreshWidgetInstallationState() }
        }
        .onChange(of: seasonal.isNovemberAccent) { _, _ in
            monthShareImage = nil
        }
    }

    // MARK: Widget 案内

    private var widgetDiscoveryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "rectangle.stack.badge.plus")
                    .font(.title2)
                    .foregroundStyle(DaylightPalette.accent)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("ホーム画面に空玉を飾る")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DaylightPalette.ink)
                    Text("アプリを開かないときも、今日の空玉と連続日数をひと目で見られます。")
                        .font(.caption)
                        .foregroundStyle(DaylightPalette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Button {
                    consumeWidgetDiscoveryCard()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(DaylightPalette.secondaryInk)
                        .frame(width: 44, height: 44)
                        .background(DaylightPalette.glass, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("ウィジェットの案内を閉じる")
            }

            Button {
                consumeWidgetDiscoveryCard()
                showWidgetGuide = true
            } label: {
                Label("追加方法を見る", systemImage: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DaylightPalette.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(DaylightPalette.glass, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(
            LinearGradient(
                colors: [.white, DaylightPalette.mist],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func consumeWidgetDiscoveryCard() {
        Haptics.selection()
        withAnimation(.easeOut(duration: 0.2)) {
            isWidgetGuideDismissed = true
        }
    }

    @MainActor
    private func refreshWidgetInstallationState() async {
        guard checksWidgetInstallation else { return }
        widgetInstallationCheckGeneration &+= 1
        let generation = widgetInstallationCheckGeneration
        let state = await TodayOrbWidgetDiscovery.installationState()
        guard TodayOrbWidgetDiscovery.isCurrent(
            resultGeneration: generation,
            currentGeneration: widgetInstallationCheckGeneration
        ) else { return }
        todayOrbWidgetInstalled = state
    }

    // MARK: 月ナビゲーション

    private var recordingGuide: some View {
        OrbRecordingGuide(orbCount: store.orbs.count) { dismiss() }
    }

    private var monthCalendar: some View {
        VStack(spacing: 10) {
            monthHeader
                .padding(.horizontal, 6)
            weekdayHeader
            orbGrid
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .padding(.bottom, 18)
        .background {
            GeometryReader { geometry in
                ZStack(alignment: .bottom) {
                    LinearGradient(colors: [Color(red: 0.10, green: 0.18, blue: 0.29),
                                            Color(red: 0.035, green: 0.065, blue: 0.12)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image("OrbGalleryShore")
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: 108, alignment: .bottom)
                        .clipped()
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                     .init(color: .white.opacity(0.18), location: 0.30),
                                                     .init(color: .white.opacity(0.58), location: 0.68),
                                                     .init(color: .white.opacity(0.91), location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
        .padding(.horizontal, -8)
    }

    private var monthHeader: some View {
        HStack {
            Button {
                shiftMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.11), in: Circle())
            }
            // 記号だけのボタンは VoiceOver が名前を読めないので、意味を付ける
            .accessibilityLabel("前の月")
            Spacer()
            Text(Self.monthTitleFormatter.string(from: displayedMonth))
                .font(.system(.title3, design: .serif).weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
            Spacer()
            Button {
                shiftMonth(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.11), in: Circle())
            }
            .accessibilityLabel("次の月")
            .opacity(canGoForward ? 1 : 0.48)
            .disabled(!canGoForward)
        }
    }

    private var canGoForward: Bool {
        !calendar.isDate(displayedMonth, equalTo: Date(), toGranularity: .month)
    }

    private func shiftMonth(by value: Int) {
        if let shifted = calendar.date(byAdding: .month, value: value, to: displayedMonth) {
            displayedMonth = shifted
            monthShareImage = nil // 月が変わったので共有画像を作り直す
        }
    }

    // MARK: グリッド

    /// 曜日の頭文字。ハードコードしていたため英語版でも「日 月 火…」と出ていた。
    /// カレンダーから取れば言語も、週の始まり(日曜/月曜)も端末に合う。
    private static var weekdaySymbols: [String] {
        var calendar = Calendar.current
        calendar.locale = .current
        let symbols = calendar.veryShortWeekdaySymbols
        // firstWeekday は 1 = 日曜。地域によっては月曜始まりなので回転させる
        let offset = calendar.firstWeekday - 1
        return Array(symbols[offset...] + symbols[..<offset])
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(Array(Self.weekdaySymbols.enumerated()), id: \.offset) { _, day in
                Text(day)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.86))
                    .frame(maxWidth: .infinity)
            }
        }
        // 7列の密集表示はAXサイズの文字を物理的に収められない。
        // 日付の完全な情報は各玉のVoiceOverラベルに残し、視覚上の重なりだけを防ぐ。
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// 表示月の日付一覧(週頭合わせの nil パディング付き)
    private var monthDays: [Date?] {
        OrbCalendarLayout.monthDays(for: displayedMonth, calendar: calendar)
    }

    private var orbGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 12) {
            ForEach(Array(monthDays.enumerated()), id: \.offset) { _, day in
                if let day {
                    daySlot(day)
                } else {
                    Color.clear.frame(height: 52)
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder
    private func daySlot(_ day: Date) -> some View {
        let dayNumber = calendar.component(.day, from: day)
        let isFuture = day > Date()
        if let orb = store.orb(for: day) {
            // 玉だけ(38pt)を押させず、日付の数字まで含めたマス全体(44pt 以上)を押せるようにする
            Button {
                Haptics.selection()
                selectedOrb = orb
            } label: {
                VStack(spacing: 3) {
                    Text("\(dayNumber)")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.86))
                        // 日付は玉の読み上げ名に入っているので重ねて読まない
                        .accessibilityHidden(true)
                    NovemberWeatherOrb(orb: orb, size: 38, enabled: seasonal.isNovemberAccent)
                        .seasonalOrbAccent(seasonal.decoration(for: orb), size: 38)
                }
                .frame(minWidth: 44, minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(orb.isMilestone
                ? String(localized: "\(orb.dateKey)の特別な空玉クリスタル、\(orb.season.label)の\(orb.timeOfDay.label)、\(orb.kind.label)")
                : String(localized: "\(orb.dateKey)の空玉、\(orb.season.label)の\(orb.timeOfDay.label)、\(orb.kind.label)")))
        } else {
            VStack(spacing: 3) {
                Text("\(dayNumber)")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.86))
                Circle()
                    .strokeBorder(
                        Color.white.opacity(isFuture ? 0.23 : 0.46),
                        style: StrokeStyle(lineWidth: 0.8, dash: isFuture ? [] : [2, 3])
                    )
                    .frame(width: 38, height: 38)
            }
            .frame(minHeight: 52)
        }
    }

    // MARK: 昨日と今日

    private func recentOrbs(yesterday: DailyOrb, today: DailyOrb) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return VStack(alignment: .leading, spacing: 8) {
            Text("記録した予報")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DaylightPalette.ink)
                .accessibilityAddTraits(.isHeader)
            layout {
                recentOrbButton(yesterday, title: "昨日")
                    .accessibilityIdentifier("orb.comparison.yesterday")
                recentOrbButton(today, title: "今日")
                    .accessibilityIdentifier("orb.comparison.today")
            }
        }
    }

    private func recentOrbButton(_ orb: DailyOrb, title: LocalizedStringKey) -> some View {
        let place = orb.placeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let location = place.isEmpty ? String(localized: "情報なし", locale: locale) : place
        let day = orb.date?.formatted(.dateTime.locale(locale).month(.abbreviated).day()) ?? orb.dateKey
        let description = orb.isMilestone
            ? String(localized: "\(day)の特別な空玉クリスタル、\(orb.season.label)の\(orb.timeOfDay.label)、\(orb.kind.label)", locale: locale)
            : String(localized: "\(day)の空玉、\(orb.season.label)の\(orb.timeOfDay.label)、\(orb.kind.label)", locale: locale)
        return Button {
            Haptics.selection()
            selectedOrb = orb
        } label: {
            VStack(spacing: 5) {
                OrbDisplayStage(orb: orb, size: 76, decoration: seasonal.decoration(for: orb))
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(verbatim: day)
                        .font(.caption)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(DaylightPalette.accent)
                }
                .foregroundStyle(DaylightPalette.ink)
                Text("\(location)・\(orb.kind.label)")
                    .font(.caption)
                    .foregroundStyle(DaylightPalette.secondaryInk)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text("\(location)・\(description)"))
        .accessibilityHint("この日の空玉を開きます")
    }

    // MARK: 統計

    private var statsRow: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                statCard(value: "\(store.count(inMonthOf: displayedMonth))", label: "この月の空玉")
                statCard(value: "\(store.streak)", label: "連続日数")
            }
            // その月に玉が1つでもあれば、振り返りカードを開ける
            if store.summary(forMonthOf: displayedMonth) != nil {
                Button {
                    Haptics.selection()
                    showMonthSummary = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles.rectangle.stack")
                            .accessibilityHidden(true)
                        Text("この月をふりかえる")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .opacity(0.6)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(DaylightPalette.ink)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .background(DaylightPalette.glass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 6)
    }

    private func statCard(value: String, label: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(.title, design: .rounded).weight(.bold))
                .foregroundStyle(DaylightPalette.ink)
            Text(label)
                .font(.caption)
                .foregroundStyle(DaylightPalette.secondaryInk)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(DaylightPalette.glass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: 空玉ずかん

    /// 図鑑表示用の代表的な玉(実際に記録された日付に関わらず、一定の見た目にする)
    private func archetype(for variant: SkyVariant, season: Season = .spring) -> DailyOrb {
        // 季節の質感を出すため、その季節の中央あたりの日付キーを使う
        let month = ["spring": "04", "summer": "07", "autumn": "10", "winter": "01"][season.rawValue] ?? "04"
        return DailyOrb(
            dateKey: "2000-\(month)-15",
            kind: variant.kind,
            tempMax: 22,
            tempMin: 16,
            humidity: 55,
            precipProbability: nil,
            placeName: "",
            timeOfDay: variant.timeOfDay
        )
    }

    private var zukanSection: some View {
        let collected = store.collectedSkies
        let entries = SkyVariant.zukanEntries
        let total = entries.count
        // 朝焼け・夕暮れは下の「季節の空」で扱うため、16マスの進捗には含めない。
        // 全時間帯を数えると 18/16 のような不正な表示になる。
        let completed = SkyVariant.zukanCollectedCount(in: collected)
        return VStack(alignment: .leading, spacing: 12) {
            let headingLayout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout())
            headingLayout {
                Text("空玉ずかん")
                    .font(.headline)
                    .foregroundStyle(DaylightPalette.ink)
                if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                Text("\(completed)/\(total) コンプリート")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(DaylightPalette.secondaryInk)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 14) {
                ForEach(entries) { variant in
                    let has = collected.contains(variant)
                    Button {
                        guard has else { return }
                        Haptics.selection()
                        selectedVariant = variant
                    } label: {
                        VStack(spacing: 5) {
                            if has {
                                OrbView(orb: archetype(for: variant), size: 46, showsSeason: false)
                            } else {
                                ZStack {
                                    Circle()
                                        .fill(Color.white.opacity(0.75))
                                    Circle()
                                        .strokeBorder(DaylightPalette.accent.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                    Image(systemName: "questionmark")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(DaylightPalette.secondaryInk)
                                }
                                .frame(width: 46, height: 46)
                            }
                            Text(has ? variant.label : "？？？")
                                .font(.caption2)
                                .foregroundStyle(DaylightPalette.secondaryInk)
                                // 日本語の「夜のくもり」は1行で収まるが、英語の
                                // "Thunderstorm at night" は省略されてしまう。
                                // 2行まで許し、縮小率も広げて語尾が切れないようにする。
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.7)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!has)
                }
            }
            Text("同じ天気でも、昼と夜では別の玉になります")
                .font(.caption2)
                .foregroundStyle(DaylightPalette.secondaryInk)

            Divider().overlay(DaylightPalette.accent.opacity(0.18))

            seasonRow
        }
        .padding(16)
        .background(DaylightPalette.glass, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// 季節の空とマジックアワーの収集状況
    private var seasonRow: some View {
        let seasons = store.collectedSeasons
        let magic = Set(store.orbs.values.map(\.timeOfDay))
        return VStack(alignment: .leading, spacing: 10) {
            Text("季節の空")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DaylightPalette.ink)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 10) {
                ForEach(Season.allCases, id: \.self) { season in
                    let has = seasons.contains(season)
                    VStack(spacing: 4) {
                        if has {
                            OrbView(orb: archetype(for: SkyVariant(kind: .clear, timeOfDay: .day), season: season), size: 40)
                        } else {
                            Circle()
                                .strokeBorder(DaylightPalette.accent.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                                .frame(width: 40, height: 40)
                        }
                        Text(has ? season.skyName : season.label)
                            // 固定サイズだと文字を大きくする設定が効かないので、可変の最小サイズにする
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(DaylightPalette.secondaryInk)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.7)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            HStack(spacing: 8) {
                ForEach([TimeOfDay.dawn, TimeOfDay.dusk], id: \.self) { time in
                    let has = magic.contains(time)
                    HStack(spacing: 6) {
                        if has {
                            OrbView(orb: archetype(for: SkyVariant(kind: .clear, timeOfDay: time)), size: 26, showsSeason: false)
                        } else {
                            Circle()
                                .strokeBorder(DaylightPalette.accent.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                                .frame(width: 26, height: 26)
                        }
                        Text(has ? time.skyLabel : String(localized: "？？？"))
                            .font(.caption2)
                            .foregroundStyle(DaylightPalette.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text("その日の空玉を初めて記録したのが日の出・日の入りの前後1時間なら、朝焼けや夕暮れが残ります")
                .font(.caption2)
                .foregroundStyle(DaylightPalette.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("orb.catalog.magicHourHint")
        }
    }

    // MARK: 共有

    @ViewBuilder
    private var shareButton: some View {
        if let image = monthShareImage {
            ShareLink(
                item: image,
                subject: Text(SoradamaShareContent.subject),
                message: Text(SoradamaShareContent.messageWithStoreLink),
                preview: SharePreview("空玉コレクション", image: image)
            ) {
                Image(systemName: "square.and.arrow.up")
                    .foregroundStyle(DaylightPalette.ink)
            }
            .accessibilityLabel("この月の空を共有")
        } else {
            // 画像生成が終わるまでの一瞬だけプレースホルダ
            Image(systemName: "square.and.arrow.up")
                .foregroundStyle(DaylightPalette.secondaryInk)
                .accessibilityHidden(true)
                .task(id: DailyOrb.key(for: displayedMonth)) { renderMonthShareImage() }
        }
    }

    private func renderMonthShareImage() {
        let renderer = ImageRenderer(content: shareCard)
        renderer.scale = 3
        if let uiImage = renderer.uiImage {
            monthShareImage = Image(uiImage: uiImage)
        }
    }

    /// X などに貼れる共有用カード
    private var shareCard: some View {
        VStack(spacing: 14) {
            Text(String(localized: "\(Self.monthTitleFormatter.string(from: displayedMonth))の空"))
                .font(.headline)
                .foregroundStyle(.white)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 8), count: 7), spacing: 10) {
                ForEach(Array(monthDays.enumerated()), id: \.offset) { _, day in
                    if let day, let orb = store.orb(for: day) {
                        NovemberWeatherOrb(orb: orb, size: 34, animated: false, enabled: seasonal.isNovemberAccent)
                    } else {
                        Circle()
                            .strokeBorder(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .frame(width: 34, height: 34)
                    }
                }
            }
            VStack(spacing: 2) {
                Text("空玉 — 空を集める天気アプリ")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                Text(SoradamaShareContent.imageFooter)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .background(
            LinearGradient(
                colors: [Color(red: 0.07, green: 0.09, blue: 0.22), Color(red: 0.16, green: 0.15, blue: 0.36)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: 詳細表示

    private func orbDetail(_ orb: DailyOrb) -> some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { selectedOrb = nil }

            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    scrollingOrbDetail(orb)
                } else {
                    ViewThatFits(in: .vertical) {
                        orbDetailContent(orb)
                            .fixedSize(horizontal: false, vertical: true)
                        scrollingOrbDetail(orb)
                    }
                }
            }
            .background {
                let daylight = orb.timeOfDay != .night
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(LinearGradient(
                        colors: daylight ? [.white, DaylightPalette.mist, DaylightPalette.sky] :
                            [Color(red: 0.09, green: 0.16, blue: 0.26), Color(red: 0.13, green: 0.20, blue: 0.33)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .overlay {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .strokeBorder(.white.opacity(daylight ? 0.8 : 0.22))
                    }
            }
            .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 16 : 44)
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 24 : 0)
        }
        .task(id: OrbShareImageKey(orb: orb, seasonal: seasonal, locale: locale, textSize: dynamicTypeSize)) {
            orbShareImage = nil
            let renderer = ImageRenderer(
                content: singleOrbShareCard(orb, decoration: seasonal.decoration(for: orb),
                                            locale: locale, novemberAccent: seasonal.isNovemberAccent)
                    .environment(\.locale, locale)
                    .environment(\.dynamicTypeSize, dynamicTypeSize)
            )
            renderer.proposedSize = ProposedViewSize(width: 360, height: nil)
            renderer.scale = 3
            if let uiImage = renderer.uiImage {
                orbShareImage = Image(uiImage: uiImage)
            }
        }
    }

    private func scrollingOrbDetail(_ orb: DailyOrb) -> some View {
        ScrollView {
            orbDetailContent(orb)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("orb.detail.scroll")
    }

    /// 詳細の横並びの行。大きな文字のときだけ縦並びにする。
    private var detailRowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
    }

    private func recordedMetric(_ title: LocalizedStringKey, percentage: Double?, ink: Color) -> some View {
        let value = Self.percentageText(percentage, locale: locale)
        let label = Text(title).font(.subheadline).foregroundStyle(ink.opacity(0.84))
        let reading = Text(verbatim: value).font(.subheadline.weight(.semibold)).monospacedDigit()
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                label.fixedSize()
                Spacer(minLength: 0)
                reading.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                label
                reading
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(verbatim: value))
    }

    /// 玉の詳細の中身。文字が折り返せるよう、1行に固定しない。
    private func orbDetailContent(_ orb: DailyOrb) -> some View {
        let daylight = orb.timeOfDay != .night
        let ink = daylight ? DaylightPalette.ink : Color.white
        let actionFill = daylight ? DaylightPalette.accent.opacity(0.12) : Color.white.opacity(0.15)
        return VStack(spacing: 14) {
            OrbDisplayStage(orb: orb, size: 154, decoration: seasonal.decoration(for: orb))
                .padding(.top, 8)
            VStack(spacing: 4) {
                if let date = orb.date {
                    Text(date.formatted(.dateTime.locale(locale).year().month().day().weekday()))
                        .font(.headline)
                        .foregroundStyle(ink)
                        .accessibilityIdentifier("orb.detail.date")
                }
                Text("\(orb.placeName)・\(orb.kind.label)")
                    .font(.subheadline)
                    .foregroundStyle(ink.opacity(0.8))
                Text("最高 \(degrees(orb.tempMax)) / 最低 \(degrees(orb.tempMin))")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ink.opacity(0.9))
                Text("予報の記録です。今の天気と異なることがあります。")
                    .font(.caption2)
                    .foregroundStyle(ink.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                recordedMetric("記録時の湿度", percentage: orb.humidity, ink: ink)
                    .accessibilityIdentifier("orb.detail.humidity")
                Divider().overlay(ink.opacity(0.14))
                recordedMetric("一日の最大降水確率", percentage: orb.precipProbability, ink: ink)
                    .accessibilityIdentifier("orb.detail.precipitation")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(ink.opacity(daylight ? 0.045 : 0.06), in: RoundedRectangle(cornerRadius: 12))

            // その日が節気・満月なら、それを主役として見せる
            if let term = orb.solarTerm {
                VStack(spacing: 2) {
                    Text(term.label)
                        .font(.system(.title3, design: .serif).weight(.semibold))
                        .foregroundStyle(daylight ? DaylightPalette.accent : Color(red: term.accent.r, green: term.accent.g, blue: term.accent.b))
                    Text(term.poem)
                        .font(.caption)
                        .foregroundStyle(ink.opacity(0.7))
                        .multilineTextAlignment(.center)
                }
            } else if let phase = orb.moonPhase, phase != .newMoon {
                Text(phase.label)
                    .font(.system(.subheadline, design: .serif).weight(.medium))
                    .foregroundStyle(daylight ? DaylightPalette.accent : Color(red: 1.0, green: 0.95, blue: 0.8))
            }

            Text("「\(OrbVoice.line(for: orb))」")
                .font(.footnote)
                .foregroundStyle(ink.opacity(0.75))
                .multilineTextAlignment(.center)

            detailRowLayout {
                if let image = orbShareImage {
                    ShareLink(
                        item: image,
                        subject: Text(SoradamaShareContent.subject),
                        message: Text(SoradamaShareContent.messageWithStoreLink),
                        preview: SharePreview("\(orb.dateKey)の空玉", image: image)
                    ) {
                        Label("共有", systemImage: "square.and.arrow.up")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(ink)
                            .padding(.horizontal, 22)
                            // 押せる範囲を 44pt 以上にする
                            .frame(minHeight: 44)
                            .background(actionFill, in: Capsule())
                    }
                    .accessibilityLabel(Self.singleOrbShareAccessibilityLabel(for: orb))
                    .accessibilityIdentifier("orb.detail.share")
                }
                Button {
                    selectedOrb = nil
                } label: {
                    // 余白と背景をラベルの側に付ける。Button の外側に付けると、
                    // カプセルの見た目のうち文字の部分しか押せなくなる
                    Text("閉じる")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(ink)
                        .padding(.horizontal, 22)
                        .frame(minHeight: 44)
                        .background(actionFill, in: Capsule())
                        .contentShape(Capsule())
                }
                .accessibilityIdentifier("orb.detail.close")
            }
            .padding(.bottom, 8)
        }
        .padding(22)
    }

    /// ずかんのマスをタップしたときの詳細(初めて出会った日と収集数)
    private func variantDetail(_ variant: SkyVariant) -> some View {
        let first = store.firstOrb(of: variant)
        let count = store.count(of: variant)
        return ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { selectedVariant = nil }

            VStack(spacing: 12) {
                OrbView(orb: archetype(for: variant), size: 110, showsSeason: false)
                    .padding(.top, 6)
                Text(variant.label)
                    .font(.headline)
                    .foregroundStyle(.white)
                if let first, let date = first.date {
                    Text("はじめて出会った日")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                    Text(date.formatted(.dateTime.locale(Locale.current).year().month().day()))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                }
                Text("これまでに \(count) 個")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
                Button {
                    selectedVariant = nil
                } label: {
                    Text("閉じる")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 26)
                        .frame(minHeight: 44)
                        .background(Color.white.opacity(0.15), in: Capsule())
                        .contentShape(Capsule())
                }
                .padding(.top, 2)
            }
            .padding(22)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.10, green: 0.12, blue: 0.28), Color(red: 0.18, green: 0.17, blue: 0.40)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 28, style: .continuous)
            )
            .padding(.horizontal, 52)
        }
    }

    /// 1日ぶんの空玉をSNSに貼れる縦型カード
    func singleOrbShareCard(_ orb: DailyOrb, decoration: SeasonalEvent?, locale: Locale = .current, novemberAccent: Bool = false) -> some View {
        VStack(spacing: 12) {
            NovemberWeatherOrb(orb: orb, size: 120, animated: false, enabled: novemberAccent)
                .seasonalOrbAccent(decoration, size: 120)
                // 季節の光の輪は玉の外側まで広がるので、飾りのある日だけ上を空けて切れないようにする
                .padding(.top, decoration == nil ? 6 : 24)
            if let date = orb.date {
                Text(date.formatted(.dateTime.locale(locale).year().month().day().weekday()))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            Text("\(orb.placeName)・\(orb.kind.label)  最高\(degrees(orb.tempMax))/最低\(degrees(orb.tempMin))")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("予報の記録です。今の天気と異なることがあります。")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("「\(OrbVoice.line(for: orb))」")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 2) {
                Text("空玉 — 空を集める天気アプリ")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                Text(SoradamaShareContent.imageFooter)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(.top, 2)
        }
        .padding(26)
        .frame(width: 360)
        .background(
            LinearGradient(
                colors: [Color(red: 0.07, green: 0.09, blue: 0.22), Color(red: 0.16, green: 0.15, blue: 0.36)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    static func singleOrbShareAccessibilityLabel(
        for orb: DailyOrb,
        locale: Locale = .current
    ) -> String {
        let date = orb.date?.formatted(
            .dateTime.locale(locale).year().month().day()
        ) ?? orb.dateKey
        return String(localized: "\(date)の空玉を共有")
    }
}

/// iOS 17 ではアプリから直接 Widget を追加できないため、OS標準の安全な手順を案内する。
/// コレクションからは一度限りのカードで、設定からはいつでも開ける。
struct WidgetGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .caption) private var stepBadgeSize: CGFloat = 28

    let showsCloseButton: Bool

    init(showsCloseButton: Bool = false) {
        self.showsCloseButton = showsCloseButton
    }

    private let previewOrb = DailyOrb(
        dateKey: "widget-guide",
        kind: .partlyCloudy,
        tempMax: 24,
        tempMin: 16,
        humidity: 55,
        precipProbability: nil,
        placeName: ""
    )

    private var steps: [LocalizedStringKey] {
        [
            "ホーム画面の何もない場所を長押しします",
            "「編集」または「＋」から「ウィジェットを追加」を選びます",
            "「空玉」を検索し、「今日の空玉」を追加します",
        ]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                widgetPreview

                Text("アプリを開かないときも、今日の空玉と連続日数をひと目で見られます。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 10)

                VStack(spacing: 14) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 12) {
                            Text(verbatim: "\(index + 1)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: stepBadgeSize, height: stepBadgeSize)
                                .background(
                                    Color(red: 0.16, green: 0.30, blue: 0.58),
                                    in: Circle()
                                )
                            Text(step)
                                .font(.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 3)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                Label(
                    "追加後にウィジェットをタップすると、空玉コレクションが開きます。",
                    systemImage: "hand.tap"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(20)
        }
        .navigationTitle("ウィジェットを追加")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }

    private var widgetPreview: some View {
        VStack(spacing: 7) {
            OrbView(orb: previewOrb, size: 76, animated: false)
            Text("今日の空玉")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 150, height: 150)
        .background(
            LinearGradient(
                colors: [Color(red: 0.07, green: 0.09, blue: 0.22), Color(red: 0.16, green: 0.15, blue: 0.36)],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 30, style: .continuous)
        )
        .accessibilityHidden(true)
    }
}

#Preview {
    OrbCollectionView()
}
