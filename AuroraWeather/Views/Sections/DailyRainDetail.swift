import SwiftUI

struct DailyRainDetail: View {
    let day: DayForecast
    let rain: DailyPrecipitation
    let timeZone: TimeZone
    let notice: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    private let accent = Color(red: 0.60, green: 0.89, blue: 1)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let notice {
                        Text(verbatim: notice)
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                        : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: 12))
                    layout {
                        metric("日別の最大降水確率", value: chance(PrecipitationProbability.displayedInteger(day.precipitationProbability)))
                            .accessibilityIdentifier("weather.daily.maximum")
                        metric("一日の予想降水量", value: RainStrength.amountText(rain.total, locale: locale))
                            .accessibilityIdentifier("weather.daily.total")
                    }
                    .padding(.horizontal, 6)

                    GlassCard {
                        if !typeSize.isAccessibilitySize {
                            labels
                        }
                        VStack(spacing: 0) {
                            ForEach(rain.periods) { period in
                                if period.id > 0 { Divider().overlay(Color.white.opacity(0.12)) }
                                periodRow(period)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("確率は各時間帯で最も高い1時間の値です。降水量は時間帯ごとの合計で、雪は水に換算しています。")
                        if let maximum = PrecipitationProbability.displayedInteger(day.precipitationProbability),
                           rain.periods.allSatisfy({ $0.probability != nil }),
                           rain.periods.compactMap(\.probability).max() != maximum {
                            Text("一日の最大値は日別予報の値です。時間別の予報とは異なる場合があります。")
                        }
                        if rain.daysAhead > 2 {
                            Text("先の日ほど、降る時間帯が変わることがあります。")
                        }
                        if rain.periods.contains(where: { $0.probability == nil || $0.millimeters == nil }) {
                            Text("「—」は予報がそろっていない項目です。")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.84))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
            }
            .background(LinearGradient(colors: [Color(red: 0.06, green: 0.14, blue: 0.24),
                                               Color(red: 0.09, green: 0.11, blue: 0.23)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
            .navigationTitle(day.date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).month().day().weekday()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Label("閉じる", systemImage: "xmark") }
                        .accessibilityIdentifier("weather.daily.close")
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func chance(_ percent: Int?) -> String {
        percent.map { "\($0)%" } ?? "—"
    }

    private func metric(_ label: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.subheadline).foregroundStyle(accent)
            Text(verbatim: value).font(.title2.weight(.semibold).monospacedDigit())
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var labels: some View {
        HStack(spacing: 4) {
            Text("時間帯").frame(maxWidth: .infinity, alignment: .leading)
            Text("降水確率").frame(maxWidth: .infinity, alignment: .trailing)
            Text("降水量").frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(accent)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 8)
        .accessibilityHidden(true)
    }

    private func periodRow(_ period: DailyPrecipitation.Period) -> some View {
        let probability = chance(period.probability)
        let amount = RainStrength.amountText(period.millimeters, locale: locale)
        let current = period.isCurrent ? String(localized: "今") : nil
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            HStack(spacing: 4) {
                Text(verbatim: period.range)
                if let current { Text(verbatim: current).font(.caption.bold()).foregroundStyle(accent) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if typeSize.isAccessibilitySize {
                Text("降水確率 \(probability)")
                Text("降水量 \(amount)")
            } else {
                Text(verbatim: probability).frame(maxWidth: .infinity, alignment: .trailing)
                Text(verbatim: amount)
                    .foregroundStyle((period.millimeters ?? 0) > 0 ? accent : Color.white.opacity(0.82))
                    .fontWeight((period.millimeters ?? 0) > 0 ? .semibold : .regular)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .font(.subheadline.monospacedDigit())
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 8)
        .padding(.vertical, 11)
        .background(accent.opacity(period.isCurrent ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([current, period.range,
                             String(localized: "降水確率 \(period.probability == nil ? String(localized: "情報なし") : probability)"),
                             String(localized: "降水量 \(period.millimeters == nil ? String(localized: "情報なし") : amount)")]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("weather.daily.period.\(period.id)")
    }
}
