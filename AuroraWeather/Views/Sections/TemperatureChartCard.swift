import SwiftUI
import Charts

/// Swift Charts による 24 時間の気温カーブ
struct TemperatureChartCard: View {
    let weather: WeatherBundle
    let units: UnitSystem
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static func hoursForDisplay(_ hours: [HourForecast], now: Date, timeZone: TimeZone) -> [HourForecast] {
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        return HourlyForecastCard.hoursForDisplay(hours, now: now, calendar: calendar)
    }

    private var points: [(date: Date, value: Double)] {
        Self.hoursForDisplay(weather.hours, now: Date(), timeZone: weather.timeZone)
            .map { ($0.date, units.convert($0.temperature)) }
    }

    var body: some View {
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

                Chart {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                        if points.count == 1 {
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
                            yEnd: .value("気温", point.value)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.white.opacity(0.32), Color.white.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("時刻", point.date),
                            y: .value("気温", point.value)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(red: 1.0, green: 0.85, blue: 0.4), Color(red: 1.0, green: 0.55, blue: 0.35)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                    }
                }
                .chartXScale(range: .plotDimension(padding: dynamicTypeSize.isAccessibilitySize ? 60 : 28))
                .chartYScale(domain: lower...upper)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: hourStride)) { value in
                        AxisGridLine()
                            .foregroundStyle(.white.opacity(0.12))
                        AxisValueLabel {
                            if let date = value.as(Date.self) {
                                Text(date.hourLabel(in: weather.timeZone))
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: dynamicTypeSize.isAccessibilitySize ? 2 : 4)) { value in
                        AxisGridLine()
                            .foregroundStyle(.white.opacity(0.12))
                        AxisValueLabel {
                            if let temperature = value.as(Double.self) {
                                Text("\(Int(temperature))°")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                        }
                    }
                }
                .frame(height: dynamicTypeSize.isAccessibilitySize ? 260 : 160)

                if points.count == 1, let point = points.first {
                    HStack {
                        Text(verbatim: point.date.hourLabel(in: weather.timeZone))
                        Spacer(minLength: 12)
                        Text(verbatim: "\(Int(point.value.rounded()))°")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
    }
}
