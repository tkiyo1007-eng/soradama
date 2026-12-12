import SwiftUI

/// 記録処理は変えず、WeatherViewModel.ensureLoaded / OrbStore.recordToday の条件を伝える。
/// 記録がない初回だけ展開し、普段のカレンダー閲覧を妨げない。
struct OrbRecordingGuide: View {
    @State private var isExpanded: Bool
    let presentation: OrbRecordingGuidePresentation
    private let highlightsCrystal: Bool
    let returnToWeather: () -> Void

    init(orbCount: Int, returnToWeather: @escaping () -> Void) {
        let presentation = OrbRecordingGuidePresentation(orbCount: orbCount)
        self.presentation = presentation
        highlightsCrystal = (1..<7).contains(orbCount)
        _isExpanded = State(initialValue: presentation.initiallyExpanded)
        self.returnToWeather = returnToWeather
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 14) {
                Text("「自分の空」に設定した地点が対象です。別の都市を見るだけでは、記録する地点は変わりません。")
                Text("空玉は端末の日付で1日1個。予報が揃えば、天気を取り直したときに更新されます。")
                if highlightsCrystal {
                    Text(presentation.summary)
                } else {
                    crystalMilestone
                }
                Text("雷雨の日や満月の夜にも、水晶の空玉に出会えます。")
                Text("通信に失敗したときや、保存済みの天気を表示するだけでは、新しい空玉は記録されません。自分の空の天気画面を下に引くと、もう一度取得できます。")
                Text("今日の予報が揃わないときは、空玉の記録を待ちます。すでに残した今日の空玉は、そのままです。")
                Text("カレンダーの玉をタップすると、その日の空を確認できます。玉がある月は「この月をふりかえる」からまとめを見られます。")
                Button(action: returnToWeather) {
                    Text("天気に戻る")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.vertical, 4)
                        .background(DaylightPalette.sky, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityHint("コレクションを閉じて天気画面に戻ります")
            }
            .font(.callout)
            .foregroundStyle(DaylightPalette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(presentation.title)
                    .font(.subheadline.weight(.semibold))
                Group {
                    if highlightsCrystal {
                        crystalMilestone
                    } else {
                        Text(presentation.summary)
                    }
                }
                .font(.footnote)
                .foregroundStyle(DaylightPalette.secondaryInk)
            }
            .foregroundStyle(DaylightPalette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 44, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .tint(DaylightPalette.accent)
        .padding(14)
        .background(DaylightPalette.glass, in: RoundedRectangle(cornerRadius: 16))
    }

    private var crystalMilestone: Text {
        Text("空玉を7日連続で集めると、7日目の玉は水晶になります。")
    }
}
