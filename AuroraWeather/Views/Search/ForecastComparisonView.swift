import SwiftUI

struct ForecastComparisonView: View {
    let model: WeatherViewModel
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var leftID: String?
    @State private var rightID: String?
    @State private var selected: Date?

    private var solid: Bool { opaque || contrast == .increased }
    private let ink = Color(red: 0.037, green: 0.079, blue: 0.148)
    private let pearl = Color(red: 0.82, green: 0.9, blue: 1)
    private var stacked: Bool { type >= .xxLarge }

    var body: some View {
        TimelineView(.everyMinute) { clock in
            let places = ComparisonForecast.registered(model)
            let left = places.first { $0.id == (leftID ?? model.selectionID) } ?? places.first
            let right = places.first { $0.id == rightID && $0.id != left?.id } ?? places.first { $0.id != left?.id }
            ScrollView {
                VStack(spacing: 22) {
                    if let left, let right {
                        comparison(left, right, all: places, now: max(Date.now, clock.date))
                    } else {
                        Text("都市を検索し、＋でマイシティに追加すると、同じ時刻の予報を比べられます。")
                            .padding()
                    }
                    WeatherAttributionFooter()
                        .tint(pearl)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 580)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14)
                .padding(.vertical, 24)
            }
            .accessibilityIdentifier("compare.scroll")
        }
        .foregroundStyle(.white)
        .tint(.white)
        .background {
            ZStack(alignment: .top) {
                ink
                if !solid {
                    Image(decorative: "AutumnDuskSky")
                        .resizable().scaledToFill()
                        .frame(maxWidth: .infinity).frame(height: 480).clipped()
                        .opacity(0.42)
                        .mask(LinearGradient(colors: [.white, .white.opacity(0.65), .clear],
                                             startPoint: .top, endPoint: .bottom))
                }
            }
            .ignoresSafeArea()
        }
        .navigationTitle("2地点を比べる")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    @ViewBuilder
    private func comparison(_ a: ComparisonForecast, _ b: ComparisonForecast,
                            all: [ComparisonForecast], now: Date) -> some View {
        // 片方が保存済みや未取得でも、もう一方の地点を基準に時刻を選べる。
        let reference = a.availability(at: now) == .usable ? a : b
        let times = reference.instants(from: now)
        let instant = selected.flatMap { times.contains($0) ? $0 : nil } ?? times.first
        let first = a.reading(at: instant, now: now)
        let second = b.reading(at: instant, now: now)
        if let instant, let zone = reference.weather?.timeZone {
            timeControl(instant, times: times, zone: zone, name: reference.place.name)
        }
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 24)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            city(a, other: b, reading: first, now: now, places: all, times: times, left: true)
            city(b, other: a, reading: second, now: now, places: all, times: times, left: false)
        }
        if let first, let second,
           let x = model.units.roundedTemperature(first.temperature),
           let y = model.units.roundedTemperature(second.temperature),
           let difference = Int(exactly: abs(Double(x) - Double(y))) {
            let cooler = placeName(x < y ? a : b, in: all)
            let delta = String(difference) + model.units.suffix
            Text(x == y ? String(localized: "気温はどちらも同じです。") :
                    String(localized: "\(cooler)のほうが\(delta)低い予報です。"))
                .font(.headline)
                .accessibilityIdentifier("compare.difference")
        }
        if [a, b].contains(where: {
            let availability = $0.availability(at: now)
            return availability != .usable && availability != .loading
        }) {
            Text("予報を更新するには、ホームでその地点を開き、下に引いてください。")
                .font(.callout)
        }
        if first != nil || second != nil {
            Text("降水確率は表示時刻からの1時間です。")
                .font(.footnote).foregroundStyle(pearl)
        }
    }

    private func timeControl(_ date: Date, times: [Date], zone: TimeZone, name: String) -> some View {
        VStack(spacing: 6) {
            Text("\(name)の現地時刻")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(pearl)
            HStack {
                changeHour(-1, from: date, times: times)
                Spacer(minLength: 4)
                Menu {
                    ForEach(times, id: \.self) { time in
                        let title = localLabel(time, in: zone, times: times)
                        Button { selected = time } label: {
                            if time == date {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(verbatim: title)
                            }
                        }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Text(verbatim: date.monthDayLabel(in: zone) + " " + date.weekdayLabel(in: zone))
                            .font(.headline)
                        HStack(spacing: 6) {
                            Text(verbatim: ForecastTimeLabels.time(date, in: zone))
                                .font(.system(.largeTitle, design: .serif).weight(.medium))
                                .minimumScaleFactor(0.6)
                            Image(systemName: "chevron.down").font(.caption.weight(.bold))
                        }
                        if let offset = ForecastTimeLabels.repeatedTimeOffset(date, among: times, in: zone) {
                            Text(verbatim: offset).font(.caption)
                        }
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("比較する時刻")
                .accessibilityValue(localLabel(date, in: zone, times: times))
                .accessibilityIdentifier("compare.time")
                Spacer(minLength: 4)
                changeHour(1, from: date, times: times)
            }
        }
        .padding(.horizontal, type.isAccessibilitySize ? 0 : 18)
    }

    private func changeHour(_ direction: Int, from date: Date, times: [Date]) -> some View {
        let target = date.addingTimeInterval(TimeInterval(direction) * 3600)
        return Button { selected = target } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 18, weight: .semibold)).frame(width: 46, height: 46).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .comparisonGlass(solid: solid)
        .disabled(!times.contains(target))
        .opacity(times.contains(target) ? 1 : 0.45)
        .accessibilityLabel(direction < 0 ? Text("1時間前") : Text("1時間後"))
        .accessibilityIdentifier(direction < 0 ? "compare.prev" : "compare.next")
    }

    private func localLabel(_ date: Date, in zone: TimeZone, times: [Date]) -> String {
        let offset = ForecastTimeLabels.repeatedTimeOffset(date, among: times, in: zone)
        return [date.monthDayLabel(in: zone), ForecastTimeLabels.time(date, in: zone), offset]
            .compactMap { $0 }.joined(separator: " ")
    }

    private func placeName(_ forecast: ComparisonForecast, in places: [ComparisonForecast]) -> String {
        let place = forecast.place
        guard places.contains(where: { $0.id != place.id && $0.place.name == place.name }) else { return place.name }
        let detail = place.isCurrentLocation ? String(localized: "現在地") : place.detail
        return detail.isEmpty ? place.name : place.name + " · " + detail
    }

    private func city(_ forecast: ComparisonForecast, other: ComparisonForecast,
                      reading: ComparisonForecast.Reading?, now: Date,
                      places: [ComparisonForecast], times: [Date], left: Bool) -> some View {
        let name = placeName(forecast, in: places)
        return VStack(spacing: 7) {
            Menu {
                ForEach(places) { option in
                    let title = placeName(option, in: places)
                    Button {
                        let opposite = option.id == other.id ? forecast.id : other.id
                        leftID = left ? option.id : opposite
                        rightID = left ? opposite : option.id
                    } label: {
                        if option.id == forecast.id {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(verbatim: title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(verbatim: name).font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier(left ? "compare.left" : "compare.right")
            if let reading, let zone = forecast.weather?.timeZone {
                let local = localLabel(reading.date, in: zone, times: times)
                Text(verbatim: local)
                    .font(.footnote).foregroundStyle(pearl)
                    .accessibilityHidden(true)
                OrbDisplayStage(orb: reading.orb, size: stacked ? 160 : 133, decoration: nil)
                    .accessibilityHidden(true)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.25), lineWidth: 0.7))
                VStack(spacing: 6) {
                    Text(verbatim: model.units.degrees(reading.temperature))
                        .font(.system(.largeTitle, design: .rounded).weight(.light))
                        .monospacedDigit().minimumScaleFactor(0.6)
                    HStack(spacing: 7) {
                        WeatherIconView(kind: reading.kind, isDay: reading.isDay).frame(width: 25, height: 25)
                            .accessibilityHidden(true)
                        Text(verbatim: reading.kind.label).font(.body)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: "drop.fill").font(.caption).accessibilityHidden(true)
                        Text(verbatim: reading.probability.map { "\($0)%" } ?? String(localized: "情報なし"))
                            .monospacedDigit()
                    }.font(.subheadline.weight(.medium)).foregroundStyle(pearl)
                }
                .padding(.top, 6)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(description(name: name, time: local, reading: reading))
                .accessibilityIdentifier(left ? "compare.first" : "compare.second")
            } else {
                Text(verbatim: status(forecast, now: now))
                    .font(.body).padding(12).frame(maxWidth: .infinity, minHeight: 175)
                    .background(ink, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func description(name: String, time: String, reading: ComparisonForecast.Reading) -> String {
        let temp = model.units.roundedTemperature(reading.temperature).map { String($0) + model.units.suffix } ?? ""
        let base = [name, time, reading.kind.label, temp].joined(separator: ", ")
        guard let probability = reading.probability else {
            return String(localized: "\(base)、表示時刻から1時間の降水確率は情報なし")
        }
        return String(localized: "\(base)、表示時刻から1時間の降水確率\(probability)パーセント")
    }

    private func status(_ forecast: ComparisonForecast, now: Date) -> String {
        switch forecast.availability(at: now) {
        case .unconfirmed: return String(localized: "現在地を確認できていません。")
        case .loading: return String(localized: "取得中…")
        case .expired: return String(localized: "天気の表示期限が切れました")
        case .saved(let time), .stale(let time):
            let label = forecast.weather.map { localLabel(time, in: $0.timeZone, times: []) } ?? ""
            return forecast.isSaved ? String(localized: "保存済みの予報（\(label)）")
                                    : String(localized: "前の予報（\(label)）")
        case .unavailable: return String(localized: "予報がありません。")
        case .usable: return String(localized: "この時刻の予報がありません。")
        }
    }
}

private extension View {
    @ViewBuilder func comparisonGlass(solid: Bool) -> some View {
        if solid { self.background(Color(red: 0.15, green: 0.28, blue: 0.42), in: Circle()) }
        else if #available(iOS 26, *) { self.glassEffect(.regular.interactive(), in: .circle) }
        else { self.background(.regularMaterial, in: Circle()) }
    }
}
