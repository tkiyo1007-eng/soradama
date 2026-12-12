import Foundation

/// Pure projection: a weather refresh is not necessarily a successful orb record.
struct OrbRecordingFeedback: Equatable {
    let event: OrbRecordResult?
    let reminderStreak: Int?
    let waiting: OrbWaitingPresentation?

    init(outcome: OrbRecordOutcome, streakRemindersEnabled: Bool) {
        switch outcome {
        case .recorded(let result):
            event = result.isFirstToday ? result : nil
            reminderStreak = streakRemindersEnabled ? result.streak : nil
            waiting = nil
        case .waitingForDailyForecast(let hasExistingOrb):
            event = nil
            reminderStreak = nil
            waiting = OrbWaitingPresentation(hasExistingOrb: hasExistingOrb)
        }
    }
}

struct OrbWaitingPresentation: Equatable {
    let hasExistingOrb: Bool

    func title(locale: Locale = .current) -> String {
        localized("空玉は日別予報待ち", locale: locale)
    }

    func status(locale: Locale = .current) -> String {
        if hasExistingOrb {
            return localized("今日の日別予報が不足しているため、保存済みの今日の空玉をそのまま残しています。", locale: locale)
        }
        return localized("今日の日別予報が不足しているため、今日の空玉はまだ記録されず、連続日数もまだ増えません。", locale: locale)
    }

    func explanation(locale: Locale = .current) -> String {
        localized("現在気温を最高・最低気温の代わりには使いません。次回の通常の天気取得で日別予報が揃えば、空玉を記録します。", locale: locale)
    }

    /// Resolve the resource language explicitly so component previews and accessibility
    /// use the same language even when the host process has a different language.
    private func localized(_ key: String.LocalizationValue, locale: Locale) -> String {
        let language = locale.language.languageCode?.identifier ?? "ja"
        let bundle = Bundle.main.path(forResource: language, ofType: "lproj")
            .flatMap { Bundle(path: $0) } ?? .main
        return String(localized: key, bundle: bundle, locale: locale)
    }

    func accessibilityLabel(locale: Locale = .current) -> String {
        [title(locale: locale), status(locale: locale), explanation(locale: locale)].joined(separator: " ")
    }
}

/// Ephemeral UI state, never persisted. Uses the same device-day key as OrbStore.
struct OrbWaitingSnapshot: Equatable {
    let presentation: OrbWaitingPresentation
    let primaryPlaceID: String
    let dateKey: String
    let expiresAt: Date

    init(presentation: OrbWaitingPresentation, primaryPlaceID: String, now: Date) {
        self.presentation = presentation
        self.primaryPlaceID = primaryPlaceID
        dateKey = DailyOrb.key(for: now)
        expiresAt = Calendar.current.dateInterval(of: .day, for: now)!.end
    }

    func visible(pageID: String, primaryPlaceID: String?, now: Date, hasTodayOrb: Bool) -> OrbWaitingPresentation? {
        guard pageID == self.primaryPlaceID, primaryPlaceID == self.primaryPlaceID,
              DailyOrb.key(for: now) == dateKey else { return nil }
        // Backup restoration may change today's stored orb while weather is still waiting.
        return OrbWaitingPresentation(hasExistingOrb: hasTodayOrb)
    }
}
