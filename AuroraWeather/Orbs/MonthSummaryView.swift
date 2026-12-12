import SwiftUI

/// ひと月の空を1枚にまとめた振り返り画面。
/// そのまま SNS に貼れるカードとして書き出せる。
struct MonthSummaryView: View {
    let summary: MonthSummary
    let orbs: [DailyOrb]
    var isolatedUnits: UnitSystem? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @State private var shareImage: Image?

    static func monthText(_ date: Date, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        // 書式ごとロケールに委ねる(日本語 "2026年8月" / 英語 "August 2026")
        formatter.setLocalizedDateFormatFromTemplate("yMMMM")
        return formatter.string(from: date)
    }

    static func monthTitle(_ date: Date, locale: Locale) -> String {
        let language = locale.language.languageCode?.identifier ?? "ja"
        let bundle = Bundle.main.path(forResource: language, ofType: "lproj")
            .flatMap(Bundle.init(path:)) ?? .main
        let format = bundle.localizedString(forKey: "%@の空", value: "%@の空", table: nil)
        return String(format: format, locale: locale, monthText(date, locale: locale))
    }

    private func degrees(_ celsius: Double) -> String {
        (isolatedUnits ?? SharedStore.units()).degrees(celsius)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.07, green: 0.09, blue: 0.22), Color(red: 0.16, green: 0.15, blue: 0.36)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 18) {
                        card(locale: locale, dynamicTypeSize: dynamicTypeSize)
                        Text("この画像を共有すると、ひと月の空をそのまま人に見せられます")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.45))
                            .multilineTextAlignment(.center)
                    }
                    .padding(16)
                }
                .accessibilityIdentifier("month.summary.content")
            }
            .navigationTitle("月の振り返り")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let shareImage {
                        ShareLink(
                            item: shareImage,
                            subject: Text(SoradamaShareContent.subject),
                            message: Text(SoradamaShareContent.messageWithStoreLink),
                            preview: SharePreview(Self.monthTitle(summary.month, locale: locale), image: shareImage)
                        ) {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundStyle(.white)
                        }
                        .accessibilityLabel("この月の空を共有")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
            .task(id: "\(locale.identifier)-\(dynamicTypeSize)") {
                // 表示言語や文字サイズが変わった場合は共有画像も更新する。
                if let uiImage = renderShareImage(locale: locale, dynamicTypeSize: dynamicTypeSize) {
                    shareImage = Image(uiImage: uiImage)
                }
            }
        }
    }

    @MainActor func renderShareImage(locale: Locale, dynamicTypeSize: DynamicTypeSize) -> UIImage? {
        let renderer = ImageRenderer(content: card(locale: locale, dynamicTypeSize: dynamicTypeSize)
            .environment(\.locale, locale)
            .environment(\.dynamicTypeSize, dynamicTypeSize))
        // 書き出し時もスマートフォン程度の幅で折り返し、文字サイズに応じて高さを伸ばす。
        renderer.proposedSize = ProposedViewSize(width: 360, height: nil)
        renderer.scale = 3
        return renderer.uiImage
    }

    private func headline(locale: Locale) -> Text {
        switch summary.highlight {
        case .firstSnow(let date):
            let day = date.formatted(.dateTime.month(.abbreviated).day().locale(locale))
            return Text("この月、最初の雪の空玉は\(day)")
        case .firstOrb: return Text("この月、最初に集めた空です")
        case .sunny: return Text("晴れの空玉が多く集まりました")
        case .rainy: return Text("雨の空玉が多く集まりました")
        case .milestone: return Text("特別な空に出会えたひと月でした")
        case .varied: return Text("いろんな空があったひと月でした")
        }
    }

    /// 共有カード本体(画面表示と書き出しで同じものを使う)
    private func card(locale: Locale, dynamicTypeSize: DynamicTypeSize) -> some View {
        VStack(spacing: 16) {
            VStack(spacing: 3) {
                // 連結だと翻訳されない。補間を含む1つのキーとして訳せるようにする
                Text(verbatim: Self.monthTitle(summary.month, locale: locale))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                headline(locale: locale)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("各空玉を保存した時の予報にもとづく記録です")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if orbs.count == 1, let orb = orbs.first {
                // まだ比較できる日がないので、その日の一玉と予報を見せる。
                OrbView(orb: orb, size: 136, animated: false)
                VStack(spacing: 5) {
                    if case .firstOrb = summary.highlight, let date = orb.date {
                        let day = date.formatted(.dateTime.month(.abbreviated).day().locale(locale))
                        Text("\(day)・\(orb.kind.label)")
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Text("最高 \(degrees(orb.tempMax)) / 最低 \(degrees(orb.tempMin))")
                        .fontWeight(.semibold)
                    if orb.isMilestone { Text("特別な玉").font(.caption) }
                }
                .font(.subheadline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                // その月に集めた玉を並べる
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 7), count: min(7, orbs.count)), spacing: 9) {
                    ForEach(orbs) { orb in
                        OrbView(orb: orb, size: 30, animated: false)
                    }
                }

                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: 10) {
                        statistics
                    }
                } else {
                    HStack(spacing: 10) {
                        statistics
                    }
                }

                VStack(spacing: 6) {
                    if let hottest = summary.hottest, let date = hottest.date {
                        highlight(
                            icon: "thermometer.sun",
                            text: "いちばん暑かったのは \(date.formatted(.dateTime.locale(locale).month().day()))の \(degrees(hottest.tempMax))"
                        )
                    }
                    if let coldest = summary.coldest, let date = coldest.date {
                        highlight(
                            icon: "thermometer.snowflake",
                            text: "いちばん寒かったのは \(date.formatted(.dateTime.locale(locale).month().day()))の \(degrees(coldest.tempMin))"
                        )
                    }
                }
            }

            VStack(spacing: 2) {
                Text("空玉 — 空を集める天気アプリ")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("App Storeで「空玉」と検索 · \(Text("#空玉"))")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(
                colors: [Color(red: 0.09, green: 0.11, blue: 0.26), Color(red: 0.19, green: 0.18, blue: 0.42)],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
    }

    @ViewBuilder private var statistics: some View {
        stat(value: "\(summary.orbCount)", label: "集めた空")
        stat(value: "\(summary.sunnyDays)", label: "晴れた日")
        stat(value: "\(summary.rainyDays)", label: "雨の日")
        if summary.milestoneCount > 0 {
            stat(value: "\(summary.milestoneCount)", label: "特別な玉")
        }
    }

    private func stat(value: String, label: LocalizedStringKey) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(.title2, design: .rounded).weight(.bold))
                .foregroundStyle(.white)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func highlight(icon: String, text: LocalizedStringKey) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
            Text(text)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 0)
        }
    }
}
