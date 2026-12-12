import SwiftUI

/// Re-evaluate the complete today-orb section at each local midnight (including DST).
struct OrbDayTimelineSchedule: TimelineSchedule {
    var calendar: Calendar = .current

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(nextDate: startDate, calendar: calendar)
    }

    struct Entries: Sequence, IteratorProtocol {
        var nextDate: Date
        let calendar: Calendar

        mutating func next() -> Date? {
            let date = nextDate
            guard let interval = calendar.dateInterval(of: .day, for: date) else { return nil }
            nextDate = interval.end
            return date
        }
    }
}

/// Keeps the weather visible while explaining why the collection was not changed.
struct OrbWaitingCard: View {
    let presentation: OrbWaitingPresentation
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(presentation.title(locale: locale), systemImage: "hourglass")
                .font(.subheadline.weight(.semibold))
            Text(presentation.status(locale: locale))
                .font(.callout)
            Text(presentation.explanation(locale: locale))
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
        }
        .foregroundStyle(.white)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(presentation.accessibilityLabel(locale: locale))
        .accessibilityIdentifier("orbWaitingCard")
    }
}
