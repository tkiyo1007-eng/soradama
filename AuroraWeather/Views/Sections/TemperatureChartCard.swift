import SwiftUI
import Charts

/// Swift Charts による 24 時間の気温カーブ
struct TemperatureChartCard: View {
    let weather: WeatherBundle
    let units: UnitSystem
    var now: Date = .now
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.skyMotionAllowed) private var canMove
    @State private var shown = false

    static func hoursForDisplay(_ hours: [HourForecast], now: Date, timeZone: TimeZone) -> [HourForecast] {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        return HourlyForecastCard.columnsForDisplay(hours, now: now, calendar: calendar)
    }

    /// 欠測した1時間をまたいで、予報を線で補間しない。
    static func segmentIDs(for dates: [Date]) -> [Int] {
        guard let first = dates.first else { return [] }
        var previous = first
        var segment = 0
        return dates.enumerated().map { index, date in
            if index > 0 && date.timeIntervalSince(previous) > 3600 + 1 { segment += 1 }
            previous = date
            return segment
        }
    }

    /// 目盛りは地点の予報時刻から選ぶ。端末のタイムゾーンで丸めると、
    /// 30分・45分単位の時差がある地点で実際の予報時刻とずれてしまう。
    static func axisDates(for dates: [Date], minimumInterval: TimeInterval) -> [Date] {
        var result: [Date] = []
        for date in dates {
            if let last = result.last, date.timeIntervalSince(last) < minimumInterval { continue }
            result.append(date)
        }
        return result
    }

    static func pointsForDisplay(
        _ hours: [HourForecast], units: UnitSystem, now: Date, timeZone: TimeZone
    ) -> [(date: Date, value: Double)] {
        hoursForDisplay(hours, now: now, timeZone: timeZone)
            .compactMap { hour in
                guard units.roundedTemperature(hour.temperature) != nil else { return nil }
                return (hour.date, units.convert(hour.temperature))
            }
    }

    var body: some View {
        let points = Self.pointsForDisplay(weather.hours, units: units, now: now, timeZone: weather.timeZone)
        GlassCard(title: "気温の推移", systemImage: "chart.xyaxis.line") {
            if points.isEmpty {
                Text("表示できる時間別予報がありません")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let values = points.map(\.value)
                let lower = (values.min() ?? 0) - 2
                let upper = (values.max() ?? 1) + 2
                let span = (points.last?.date.timeIntervalSince(points.first?.date ?? .now) ?? 0)
                let hourStride = span <= 6 * 3600
                    ? (dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    : (dynamicTypeSize.isAccessibilitySize ? 12 : 6)

                let segmentIDs = Self.segmentIDs(for: points.map(\.date))
                let segmentCounts = Dictionary(segmentIDs.map { ($0, 1) }, uniquingKeysWith: +)
                Chart {
                    ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                        if segmentCounts[segmentIDs[index]] == 1 {
                            PointMark(
                                x: .value("時刻", point.date),
                                y: .value("気温", point.value)
                            )
                            .symbolSize(64)
                            .foregroundStyle(Color(red: 1.0, green: 0.75, blue: 0.38))
                        }

                        AreaMark(
                            x: .value("時刻", point.date),
                            yStart: .value("下限", lower),
                            yEnd: .value("気温", point.value),
                            series: .value("区間", segmentIDs[index])
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(red: 1, green: 0.72, blue: 0.46).opacity(0.31), Color.cyan.opacity(0.028)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("時刻", point.date),
                            y: .value("気温", point.value),
                            series: .value("区間", segmentIDs[index])
                        )
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(red: 1, green: 0.70, blue: 0.46), Color(red: 1, green: 0.86, blue: 0.60),
                                         Color(red: 0.52, green: 0.88, blue: 1)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                }
                .chartXScale(range: .plotDimension(padding: dynamicTypeSize.isAccessibilitySize ? 60 : 28))
                .chartYScale(domain: lower...upper)
                .chartXAxis {
                    AxisMarks(values: Self.axisDates(for: points.map(\.date), minimumInterval: Double(hourStride) * 3600)) { value in
                        AxisGridLine()
                            .foregroundStyle(.white.opacity(0.12))
                        AxisValueLabel {
                            if !dynamicTypeSize.isAccessibilitySize, let date = value.as(Date.self) {
                                Text(verbatim: chartTimeLabel(date))
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: dynamicTypeSize.isAccessibilitySize ? 2 : 4)) { value in
                        AxisGridLine()
                            .foregroundStyle(.white.opacity(0.12))
                        AxisValueLabel {
                            if let temperature = value.as(Double.self),
                               temperature.isFinite,
                               let integer = Int(exactly: temperature.rounded(.towardZero)) {
                                Text("\(integer)°")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                    }
                }
                .monospacedDigit()
                .frame(height: dynamicTypeSize.isAccessibilitySize ? 260 : 160)
                // Only the light settles in. Never animate the data between two forecasts.
                .saturation(shown || reduced || !canMove ? 1 : 0.62)
                .onGeometryChange(for: Bool.self) { proxy in
                    guard let viewport = proxy.bounds(of: .scrollView(axis: .vertical)) else { return true }
                    return viewport.intersects(CGRect(origin: .zero, size: proxy.size))
                } action: { visible in
                    if visible && !shown {
                        withAnimation(reduced || !canMove ? nil : .easeOut(duration: 0.42)) { shown = true }
                    }
                }

                if dynamicTypeSize.isAccessibilitySize, points.count > 1,
                   let first = points.first, let last = points.last {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("開始: \(OfflineBanner.fetchedAtLabel(first.date, timeZone: weather.timeZone, locale: locale))")
                            .accessibilityIdentifier("weather.chart.start")
                        Text("終了: \(OfflineBanner.fetchedAtLabel(last.date, timeZone: weather.timeZone, locale: locale))")
                            .accessibilityIdentifier("weather.chart.end")
                    }
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if points.count == 1, let point = points.first {
                    HStack {
                        Text(verbatim: chartTimeLabel(point.date))
                        Spacer(minLength: 12)
                        Text(verbatim: Int(exactly: point.value.rounded()).map { "\($0)°" } ?? "--°")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
    }

    private func chartTimeLabel(_ date: Date) -> String {
        let label = ForecastTimeLabels.time(date, in: weather.timeZone)
        guard let offset = ForecastTimeLabels.repeatedTimeOffset(date, among: weather.hours.map(\.date), in: weather.timeZone) else { return label }
        return "\(label)\n\(offset)"
    }
}
