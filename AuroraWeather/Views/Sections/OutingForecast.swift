import SwiftUI

extension OutingForecast.Stop {
    var name: String {
        switch hour {
        case 8: tomorrow ? String(localized: "明日の朝") : String(localized: "朝")
        case 12: tomorrow ? String(localized: "明日の昼") : String(localized: "お昼")
        default: tomorrow ? String(localized: "明日の帰り") : String(localized: "帰り")
        }
    }
}

extension OutingForecast {
    /// 比較は同じ日だけ。表示中の両端を丸めてから引き、華氏の差も表示と一致させる。
    func change(from current: Double, units: UnitSystem) -> String? {
        let today = stops.filter { !$0.tomorrow }
        let tomorrow = today.isEmpty
        let points = tomorrow ? stops : today
        guard let first = points.first else { return nil }
        let reference = tomorrow ? first.forecast?.temperature : current
        guard let reference, let base = units.roundedTemperature(reference) else { return nil }
        let targets = points.compactMap { stop -> HourForecast? in
            if tomorrow && stop.hour == first.hour { return nil }
            return stop.forecast
        }
        guard let stop = targets.max(by: {
            abs($0.temperature - reference) < abs($1.temperature - reference)
        }), abs(stop.temperature - reference) >= 5,
           let other = units.roundedTemperature(stop.temperature),
           let difference = Int(exactly: abs(Double(other) - Double(base))) else { return nil }
        let clock = ForecastTimeLabels.time(stop.date, in: zone)
        if tomorrow {
            return stop.temperature < reference
                ? String(localized: "明日の\(clock)は朝より\(difference)°低め")
                : String(localized: "明日の\(clock)は朝より\(difference)°高め")
        }
        return stop.temperature < reference
            ? String(localized: "\(clock)は今より\(difference)°低め")
            : String(localized: "\(clock)は今より\(difference)°高め")
    }
}

struct OutingForecastView: View {
    let outlook: OutingForecast
    let units: UnitSystem
    let current: Double
    let onSelect: (Date) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let stacked = textSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 0))
        VStack(spacing: 8) {
            layout {
                ForEach(outlook.stops) { stop in
                    if stop.id != outlook.stops.first?.id {
                        Rectangle().fill(.white.opacity(0.22))
                            .frame(width: stacked ? nil : 1, height: stacked ? 1 : 62)
                            .accessibilityHidden(true)
                    }
                    stopView(stop, stacked: stacked)
                        .frame(maxWidth: .infinity)
                }
            }
            if let change = outlook.change(from: current, units: units) {
                Text(verbatim: change)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("weather.outing.change")
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
        .background(Color(red: 0.055, green: 0.16, blue: 0.29).opacity(0.87),
                    in: RoundedRectangle(cornerRadius: 21, style: .continuous))
    }

    @ViewBuilder private func stopView(_ stop: OutingForecast.Stop, stacked: Bool) -> some View {
        let time = ForecastTimeLabels.time(stop.date, in: outlook.zone)
        let japanese = Locale.current.language.languageCode?.identifier == "ja"
        let heading = Group {
            if japanese {
                Text(verbatim: "\(stop.name) \(time)")
            } else {
                // Keep the time and AM/PM on one line, even in a narrow column.
                VStack(spacing: 1) {
                    Text(verbatim: stop.tomorrow ? String(localized: "明日") : stop.name)
                    Text(verbatim: time)
                }
            }
        }
        .font(.footnote.weight(.semibold))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        if let hour = stop.forecast {
            let temperature = units.degrees(hour.temperature)
            let chance = HourlyForecastCard.precipitationText(stop.probability)
            let spoken = stop.probability == nil ? String(localized: "降水確率は不明") : String(localized: "降水確率\(chance)")
            Button {
                onSelect(stop.date)
            } label: {
                VStack(spacing: 5) {
                    heading
                    HStack(spacing: 6) {
                        WeatherIconView(kind: hour.kind, isDay: hour.isDay)
                            .frame(width: stacked ? 32 : 23, height: stacked ? 32 : 23)
                        Text(verbatim: temperature).font(.title3.weight(.semibold))
                    }
                    Label { Text(verbatim: chance) } icon: { Image(systemName: "drop.fill") }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(red: 0.72, green: 0.91, blue: 1))
                }
                .monospacedDigit()
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(SkyPress())
            .accessibilityLabel(Text(verbatim: [stop.name, time, hour.kind.label, temperature, spoken].joined(separator: japanese ? "、" : ", ")))
            .accessibilityHint("この時間帯の予報を見る")
            .accessibilityIdentifier("weather.outing.\(stop.hour)")
        } else {
            VStack(spacing: 5) {
                heading
                Text("予報なし").font(.caption)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
