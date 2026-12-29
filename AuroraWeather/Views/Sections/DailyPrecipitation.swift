import Foundation

/// The hourly values belong to the hour *ending* at the timestamp.
/// A missing hour invalidates the corresponding total, not the other metric.
struct DailyPrecipitation {
    struct Period: Identifiable {
        let id: Int
        let probability: Int?
        let millimeters: Double?
        let isCurrent: Bool

        var range: String { DailyPrecipitation.range(id * 3, id * 3 + 3) }
    }

    private struct Slot {
        let hour: Int
        let end: Date
        let probability: Double?
        let amount: Double?
        let kind: WeatherKind?
    }

    let periods: [Period]
    let total: Double?
    let summaryAmount: Double?
    let summary: String
    let coverage: String?
    let daysAhead: Int

    init?(day: DayForecast, now: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let hours = day.precipitationHours, !hours.isEmpty,
              let interval = calendar.dateInterval(of: .day, for: day.date),
              let distance = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: interval.start).day,
              distance >= 0, interval.duration.truncatingRemainder(dividingBy: 3600) == 0 else { return nil }
        daysAhead = distance
        let byEnd = Dictionary(grouping: hours, by: \.end)
        // Iterate over elapsed hours, not the wall clock. A repeated autumn hour counts twice.
        let slots = (0..<Int(interval.duration / 3600)).map { index in
            let start = interval.start.addingTimeInterval(Double(index) * 3600)
            let end = start.addingTimeInterval(3600)
            let matches = byEnd[end]
            let value = matches?.count == 1 ? matches?.first : nil
            return Slot(hour: calendar.component(.hour, from: start), end: end,
                        probability: PrecipitationProbability.valid(value?.probability),
                        amount: HourForecast.validAmount(value?.millimeters), kind: value?.kind)
        }
        guard slots.contains(where: { $0.probability != nil || $0.amount != nil }) else { return nil }
        total = Self.sum(slots)
        periods = (0..<8).map { index in
            let part = slots.filter { $0.hour / 3 == index }
            let chances = part.compactMap(\.probability)
            let maximum = chances.count == part.count ? chances.max() : nil
            return Period(id: index, probability: PrecipitationProbability.displayedInteger(maximum),
                          millimeters: Self.sum(part),
                          isCurrent: part.contains { $0.end > now && $0.end.addingTimeInterval(-3600) <= now })
        }

        // At 19:32 use the complete 19–20 forecast, never a prorated estimate.
        var remaining = slots.filter { $0.end > now }
        // The final forecast day may stop at 23:00. Name the exact window, never call it a daily total.
        let shortDay = remaining.count > 1 && remaining.last?.hour == 23 && byEnd[interval.end] == nil
        if shortDay { remaining.removeLast() }
        let amount = Self.sum(remaining)
        summaryAmount = amount
        let startHour = remaining.first?.hour ?? 0
        if shortDay, amount != nil {
            coverage = Self.range(startHour, 23)
        } else if distance == 0 {
            coverage = String(localized: "\(startHour)時以降")
        } else {
            coverage = nil
        }
        if let amount, amount > 0 {
            summary = Self.timing(remaining, near: distance <= 2, wholeDay: startHour == 0 && !shortDay)
        } else if amount == 0 {
            // Other models can still predict a significant chance of precipitation.
            let chances = remaining.compactMap(\.probability)
            if chances.count == remaining.count, let peak = chances.max(), peak >= 50,
               let percent = PrecipitationProbability.displayedInteger(peak) {
                summary = String(localized: "降水確率は最大\(percent)%")
            } else {
                summary = String(localized: "予想降水量")
            }
        } else {
            summary = String(localized: "降水量の情報不足")
        }
    }

    private static func sum(_ slots: [Slot]) -> Double? {
        let values = slots.compactMap(\.amount)
        guard !slots.isEmpty, values.count == slots.count else { return nil }
        return HourForecast.validAmount(values.reduce(0, +))
    }

    private static func range(_ first: Int, _ last: Int) -> String {
        String(localized: "\(first)〜\(last)時")
    }

    private static func partName(_ index: Int) -> String {
        switch index {
        case 0: String(localized: "未明")
        case 1: String(localized: "明け方")
        case 2: String(localized: "朝")
        case 3: String(localized: "午前中")
        case 4: String(localized: "昼ごろ")
        case 5: String(localized: "夕方")
        case 6: String(localized: "夜")
        default: String(localized: "夜遅く")
        }
    }

    private static func timing(_ slots: [Slot], near: Bool, wholeDay: Bool) -> String {
        let wet = slots.indices.filter { (slots[$0].amount ?? 0) > 0 }
        guard let first = wet.first, let last = wet.last else { return String(localized: "予想降水量") }
        let kinds = wet.map { slots[$0].kind }
        let phase: String
        if kinds.allSatisfy({ $0 == .rain || $0 == .drizzle }) {
            phase = kinds.allSatisfy { $0 == .drizzle } ? WeatherKind.drizzle.label : WeatherKind.rain.label
        } else if kinds.allSatisfy({ $0 == .snow }) {
            phase = WeatherKind.snow.label
        } else {
            // Includes snow/rain transitions, thunder, and unknown or inconsistent weather codes.
            phase = String(localized: "降水")
        }
        let continuous = last - first + 1 == wet.count
        if wholeDay && wet.count * 5 >= slots.count * 4 { return String(localized: "ほぼ一日\(phase)") }
        if near {
            let bands = Set(wet.map { slots[$0].hour / 3 })
            let start = partName(slots[first].hour / 3)
            let end = partName(slots[last].hour / 3).lowercased()
            if bands.count == 1 { return String(localized: "\(start)に\(phase.lowercased())") }
            let from = start.lowercased()
            if continuous {
                if last == slots.count - 1 && first > 0 { return String(localized: "\(from)から\(phase)") }
                if first == 0 { return String(localized: "\(end)まで\(phase)") }
                return String(localized: "\(from)から\(end)に\(phase)")
            }
            if bands.count == 2 { return String(localized: "\(from)と\(end)に\(phase)") }
        }
        if !continuous { return String(localized: "断続的に\(phase.lowercased())") }
        if wet.count <= 3 { return String(localized: "一時\(phase.lowercased())") }
        if wet.count >= 8 { return String(localized: "長く続く\(phase.lowercased())") }
        return String(localized: "数時間の\(phase.lowercased())")
    }
}
