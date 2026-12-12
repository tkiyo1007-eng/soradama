import SwiftUI

/// 地点名と予報対象日時をひとまとめにし、幅が足りないときは時刻を次の行に送る。
struct WatchForecastHeading: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var textSize
    let placeName: String
    let forecastDate: Date
    let timeZone: TimeZone
    let isCached: Bool

    var body: some View {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: timeZone)
        let sameYear = calendar.isDate(forecastDate, equalTo: .now, toGranularity: .year)
        let dayStyle = textSize.isAccessibilitySize ? style.month(.twoDigits).day(.twoDigits) : style.month(.abbreviated).day()
        let day = forecastDate.formatted(sameYear ? dayStyle : dayStyle.year())
        // Let SwiftUI wrap before AM/PM on the narrowest faces.
        let clock = forecastDate.formatted(style.hour().minute())
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
        let dayLabel = textSize.isAccessibilitySize ? Text(verbatim: day).font(.caption2) : Text("\(day)の予報").font(.caption2)
        let clockFont: Font = textSize.isAccessibilitySize ? .caption : .callout
        let clockLabel = Text(verbatim: clock)
            .font(clockFont.weight(.semibold))
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)

        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: placeName)
                .font(textSize.isAccessibilitySize ? .footnote.weight(.bold) : .headline)
            if isCached {
                Text("保存済み予報")
                    .font(.caption2.weight(.semibold))
                    .accessibilityLabel(Text("保存済みの天気"))
            } else if textSize.isAccessibilitySize {
                Text("予報日時")
                    .font(.caption2)
                    .accessibilityHidden(true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    dayLabel
                    clockLabel
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 0) {
                    dayLabel
                    clockLabel
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("天気の対象日時: \(ForecastTimeLabels.dateTime(forecastDate, in: timeZone, locale: locale))"))
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, textSize.isAccessibilitySize ? 4 : 8)
        .padding(.vertical, 5)
        .foregroundStyle(.white)
        .background(.black.opacity(0.56), in: RoundedRectangle(cornerRadius: 10))
    }
}
