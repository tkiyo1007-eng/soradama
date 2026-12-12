import Testing
import SwiftUI
@testable import AuroraWeather

/// No ViewModel initialization, singleton store, defaults, network, or App Group access.
struct OrbRecordingFeedbackTests {
    @Test("欠測時は既存の有無と通知設定にかかわらず成功演出も予約もない", arguments: [false, true], [false, true])
    func waiting(hasExisting: Bool, reminders: Bool) {
        let feedback = OrbRecordingFeedback(
            outcome: .waitingForDailyForecast(hasExistingOrb: hasExisting),
            streakRemindersEnabled: reminders
        )
        #expect(feedback.event == nil)
        #expect(feedback.reminderStreak == nil)
        #expect(feedback.waiting?.hasExistingOrb == hasExisting)
    }

    @Test("正常記録は初回演出と通知設定を維持する", arguments: [false, true], [false, true])
    func recorded(first: Bool, reminders: Bool) {
        let result = OrbRecordResult(isFirstToday: first, streak: 3, isMilestone: false, isNewKind: true)
        let feedback = OrbRecordingFeedback(outcome: .recorded(result), streakRemindersEnabled: reminders)
        #expect(feedback.event == (first ? result : nil))
        #expect(feedback.reminderStreak == (reminders ? 3 : nil))
        #expect(feedback.waiting == nil)
    }

    @Test("待機表示は同じホーム地点・端末当日だけに限定する")
    func pendingScope() throws {
        let now = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 12)))
        let pending = OrbWaitingSnapshot(
            presentation: OrbWaitingPresentation(hasExistingOrb: true),
            primaryPlaceID: "home", now: now
        )
        #expect(pending.visible(pageID: "home", primaryPlaceID: "home", now: now, hasTodayOrb: true) != nil)
        #expect(pending.visible(pageID: "other", primaryPlaceID: "home", now: now, hasTodayOrb: true) == nil)
        #expect(pending.visible(pageID: "home", primaryPlaceID: "other", now: now, hasTodayOrb: true) == nil)
        #expect(pending.visible(pageID: "home", primaryPlaceID: nil, now: now, hasTodayOrb: true) == nil)
        #expect(pending.visible(pageID: "home", primaryPlaceID: "home", now: pending.expiresAt, hasTodayOrb: true) == nil)
        #expect(pending.visible(pageID: "home", primaryPlaceID: "home", now: pending.expiresAt.addingTimeInterval(-1), hasTodayOrb: true) != nil)
        #expect(pending.dateKey == DailyOrb.key(for: now))
    }

    @Test("待機中のバックアップ復元後は現在の当日空玉の有無で説明する", arguments: [false, true])
    func pendingReflectsRestoredOrb(initiallyExisting: Bool) {
        let now = Date(timeIntervalSince1970: 1_794_225_600)
        let pending = OrbWaitingSnapshot(
            presentation: OrbWaitingPresentation(hasExistingOrb: initiallyExisting),
            primaryPlaceID: "home", now: now
        )
        // Inject current storage visibility only; no real backup or store access.
        let before = pending.visible(pageID: "home", primaryPlaceID: "home", now: now, hasTodayOrb: initiallyExisting)
        #expect(before?.hasExistingOrb == initiallyExisting)
        let restored = pending.visible(pageID: "home", primaryPlaceID: "home", now: now, hasTodayOrb: true)
        #expect(restored?.hasExistingOrb == true)
        let absent = pending.visible(pageID: "home", primaryPlaceID: "home", now: now, hasTodayOrb: false)
        #expect(absent?.hasExistingOrb == false)
    }

    @Test("成功→待機→回復で古い成功イベントが残らない")
    func transition() {
        let result = OrbRecordResult(isFirstToday: true, streak: 2, isMilestone: false, isNewKind: false)
        var feedback = OrbRecordingFeedback(outcome: .recorded(result), streakRemindersEnabled: true)
        #expect(feedback.event == result)
        feedback = OrbRecordingFeedback(outcome: .waitingForDailyForecast(hasExistingOrb: true), streakRemindersEnabled: true)
        #expect(feedback.event == nil)
        #expect(feedback.reminderStreak == nil)
        feedback = OrbRecordingFeedback(outcome: .recorded(result), streakRemindersEnabled: true)
        #expect(feedback.waiting == nil)
        #expect(feedback.event == result)
    }

    @Test("待機説明は日英とも保持・未作成を区別し読み上げにも全情報を含む", arguments: ["ja", "en"])
    func localizedExplanation(language: String) {
        let locale = Locale(identifier: language)
        let existing = OrbWaitingPresentation(hasExistingOrb: true)
        let missing = OrbWaitingPresentation(hasExistingOrb: false)
        #expect(existing.status(locale: locale) != missing.status(locale: locale))
        for presentation in [existing, missing] {
            #expect(presentation.accessibilityLabel(locale: locale).contains(presentation.title(locale: locale)))
            #expect(presentation.accessibilityLabel(locale: locale).contains(presentation.status(locale: locale)))
            #expect(presentation.accessibilityLabel(locale: locale).contains(presentation.explanation(locale: locale)))
        }
        if language == "en" {
            #expect(existing.status(locale: locale).contains("unchanged"))
            #expect(missing.status(locale: locale).contains("streak"))
            #expect(missing.explanation(locale: locale).contains("current temperature"))
        } else {
            #expect(missing.status(locale: locale).contains("連続日数"))
        }
    }
}

@MainActor
struct OrbWaitingRenderTests {
    @Test("実画面と同じ待機Timelineは午前0時前の初回に現在日付のカードを表示")
    func timelineInitiallyShowsPendingCard() async throws {
        let startedAt = Date()
        let pending = OrbWaitingSnapshot(presentation: OrbWaitingPresentation(hasExistingOrb: false), primaryPlaceID: "home", now: startedAt)
        var contextDates: [Date] = []
        let schedule = OrbDayTimelineSchedule()
        #expect(Array(schedule.entries(from: startedAt, mode: .normal).prefix(2)) == [startedAt, pending.expiresAt])
        #expect(Array(schedule.entries(from: pending.expiresAt, mode: .normal).prefix(1)) == [pending.expiresAt])
        let content = TimelineView(schedule) { context in
            let _ = contextDates.append(context.date)
            if let waiting = pending.visible(pageID: "home", primaryPlaceID: "home", now: context.date, hasTodayOrb: false) {
                OrbWaitingCard(presentation: waiting)
            }
        }
        .padding(16)
        .frame(width: 390)
        .background(Color(red: 0.06, green: 0.12, blue: 0.22))
        .environment(\.locale, Locale.current)
        .environment(\.dynamicTypeSize, .large)
        .environment(\.colorScheme, .dark)
        let host = UIHostingController(rootView: content)
        host.safeAreaRegions = []
        let fitting = host.sizeThatFits(in: CGSize(width: 390, height: 4000))
        #expect(fitting.height > 100 && fitting.height < 4000)
        let bounds = CGRect(x: 0, y: 0, width: 390, height: ceil(fitting.height))
        let window = UIWindow(frame: bounds)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = bounds
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        #expect(!contextDates.isEmpty)
        #expect(contextDates.allSatisfy { $0 >= startedAt && $0 < pending.expiresAt && DailyOrb.key(for: $0) == pending.dateKey })
        if let folder = ProcessInfo.processInfo.environment["SORADAMA_RENDER_ORB_WAIT"] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
                host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
            }
            try #require(image.pngData()).write(to: URL(fileURLWithPath: folder).appendingPathComponent("orb-wait-timeline-initial.png"))
            let evidence: [String: Any] = ["startedAt": startedAt.timeIntervalSince1970, "expiresAt": pending.expiresAt.timeIntervalSince1970, "contextDates": contextDates.map(\.timeIntervalSince1970), "deviceDateKey": pending.dateKey, "renderHeight": fitting.height]
            try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: folder).appendingPathComponent("timeline-initial-evidence.json"))
        }
    }

    /// Eight synthetic component captures. No production model or storage is instantiated.
    @Test("日別予報待ちカードを書き出す（指定時のみ）")
    func renderWaitingCards() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SORADAMA_RENDER_ORB_WAIT"] else { return }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for language in ["ja", "en"] {
            for large in [false, true] {
                for existing in [false, true] {
                    let presentation = OrbWaitingPresentation(hasExistingOrb: existing)
                    let content = OrbWaitingCard(presentation: presentation)
                        .padding(16)
                        .frame(width: 390)
                        .background(Color(red: 0.06, green: 0.12, blue: 0.22))
                        .environment(\.locale, Locale(identifier: language))
                        .environment(\.dynamicTypeSize, large ? .accessibility5 : .large)
                        .environment(\.colorScheme, .dark)
                    let host = UIHostingController(rootView: content)
                    // A standalone component has no screen safe area. Use the same
                    // geometry before and after attaching it to the synthetic window.
                    host.safeAreaRegions = []
                    let fitting = host.sizeThatFits(in: CGSize(width: 390, height: 4000))
                    #expect(fitting.height > 100 && fitting.height < 4000)
                    let bounds = CGRect(x: 0, y: 0, width: 390, height: ceil(fitting.height))
                    let window = UIWindow(frame: bounds)
                    window.rootViewController = host
                    window.isHidden = false
                    host.view.frame = bounds
                    host.view.layoutIfNeeded()
                    try await Task.sleep(for: .milliseconds(150))
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 2
                    let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
                        host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
                    }
                    window.isHidden = true
                    let name = "orb-wait-\(language)-\(large ? "largest" : "standard")-\(existing ? "preserved" : "unrecorded").png"
                    let data = try #require(image.pngData())
                    try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
                }
            }
        }
    }
}

@MainActor struct OrbTimelineBoundaryIntegrationTests {
    private func captureBoundary(_ host: UIHostingController<some View>, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["SORADAMA_RENDER_ORB_WAIT"] else { return }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        try #require(image.pngData()).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
    }

    @Test("実SwiftUI Timelineの短縮合成境界で待機カードが消え、期限後再生成でも戻らない")
    func syntheticMidnightTransition() async throws {
        let logicalBefore = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 23, minute: 59, second: 59)))
        let pending = OrbWaitingSnapshot(presentation: .init(hasExistingOrb: false), primaryPlaceID: "home", now: logicalBefore)
        // Only the test maps a 2s real timer to a synthetic midnight; OS clock is untouched.
        let realBoundary = Date().addingTimeInterval(2)
        let offset = pending.expiresAt.timeIntervalSince(realBoundary)
        var observations: [(Date, Bool)] = []
        let content = TimelineView(OrbTranslatedDaySchedule(offset: offset)) { context in
            let logicalNow = context.date.addingTimeInterval(offset)
            let waiting = pending.visible(pageID: "home", primaryPlaceID: "home", now: logicalNow, hasTodayOrb: false)
            let _ = observations.append((context.date, waiting != nil))
            if let waiting { OrbWaitingCard(presentation: waiting) }
        }.padding(16).frame(width: 390)
            .background(Color(red: 0.06, green: 0.12, blue: 0.22))
            .environment(\.colorScheme, .dark)
        let host = UIHostingController(rootView: content)
        host.safeAreaRegions = []
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 500)
        window.rootViewController = host; window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.frame = window.bounds; host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let beforeHeight = host.view.intrinsicContentSize.height
        #expect(observations.contains { $0.1 })
        #expect(beforeHeight > 100)
        try captureBoundary(host, name: "synthetic-before.png")
        try await Task.sleep(for: .milliseconds(2400))
        host.view.setNeedsLayout(); host.view.layoutIfNeeded()
        let afterHeight = host.view.intrinsicContentSize.height
        #expect(observations.contains { $0.0 >= realBoundary && !$0.1 })
        #expect(observations.last?.1 == false)
        #expect(afterHeight < 60)
        try captureBoundary(host, name: "synthetic-after.png")
        // Re-create after expiry: equivalent to view disposal/recreation, not actual OS backgrounding.
        var resumedVisible: Bool?
        let resumed = UIHostingController(rootView: TimelineView(OrbTranslatedDaySchedule(offset: offset)) { context in
            let visible = pending.visible(pageID: "home", primaryPlaceID: "home", now: context.date.addingTimeInterval(offset), hasTodayOrb: false) != nil
            let _ = (resumedVisible = visible)
            Color.clear.frame(height: visible ? 200 : 0)
        })
        _ = resumed.sizeThatFits(in: CGSize(width: 390, height: 4000))
        #expect(resumedVisible == false)
        if let folder = ProcessInfo.processInfo.environment["SORADAMA_RENDER_ORB_WAIT"] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let evidence: [String: Any] = ["realBoundary": realBoundary.timeIntervalSince1970, "logicalMidnight": pending.expiresAt.timeIntervalSince1970,
              "beforeHeight": beforeHeight, "afterHeight": afterHeight, "resumedVisible": resumedVisible ?? true, "sceneState": scene.activationState.rawValue,
              "observations": observations.map { ["realDate": $0.0.timeIntervalSince1970, "visible": $0.1] as [String: Any] }]
            try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: folder).appendingPathComponent("synthetic-boundary.json"))
        }
    }
}

/// Test-only translation of production schedule dates; does not change any OS clock.
private struct OrbTranslatedDaySchedule: TimelineSchedule {
    let offset: TimeInterval
    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        AnySequence(OrbDayTimelineSchedule().entries(from: startDate.addingTimeInterval(offset), mode: mode).lazy.map { $0.addingTimeInterval(-offset) })
    }
}
