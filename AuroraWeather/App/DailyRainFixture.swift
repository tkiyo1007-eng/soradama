#if DEBUG
import Foundation

/// 画像の気温・天気・最大確率に、比較用の架空の時間別予報を組み合わせる。
enum DailyRainFixture {
    static func days(start: Date, calendar: Calendar) -> [DayForecast] {
        let samples: [(low: Int, high: Int, maximum: Double, rain: [(hours: Range<Int>, mm: Double)])] = [
            (6, 8, 100, [(7..<9, 2.5), (20..<23, 1)]),
            (3, 7, 92, [(6..<9, 0.3)]),
            (4, 12, 99, [(16..<24, 1.5)]),
            (3, 11, 100, [(0..<24, 1)]),
            (5, 6, 100, [(13..<14, 0.5)]),
            (4, 6, 100, [(5..<7, 0.5), (12..<14, 1), (19..<22, 0.5)]),
            (6, 8, 100, [(8..<16, 2)]),
            (6, 7, 100, [(1..<3, 0.3), (19..<21, 0.3)]),
            (6, 8, 100, [(0..<18, 2)]),
            (3, 7, 100, [(9..<15, 1)])
        ]
        return samples.enumerated().map { index, sample in
            let date = calendar.date(byAdding: .day, value: index, to: start)!
            let kind: WeatherKind = index == 1 ? .drizzle : .rain
            // 翌日0時の値がない最終日は、23〜24時の雨量を0とみなさない。
            let count = index == samples.count - 1 ? 23 : 24
            let hours = (0..<count).map { hour -> PrecipitationHour in
                let mm = sample.rain.first { $0.hours.contains(hour) }?.mm ?? 0
                let peak = hour == sample.rain.first?.hours.lowerBound
                let chance = peak ? sample.maximum : (mm > 0 ? 75.0 : 10.0)
                return PrecipitationHour(end: date.addingTimeInterval(Double(hour + 1) * 3600),
                                         probability: chance, millimeters: mm, kind: mm > 0 ? kind : .cloudy)
            }
            return DayForecast(id: index, date: date, kind: kind,
                               tempMax: Double(sample.high), tempMin: Double(sample.low),
                               precipitationProbability: sample.maximum, precipitationHours: hours)
        }
    }
}
#endif
