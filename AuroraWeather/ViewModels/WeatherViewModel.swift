import Foundation
import Observation
import CoreLocation
import WidgetKit

@MainActor private final class WeakPlacesModel {
    weak var value: WeatherViewModel?
    init(_ value: WeatherViewModel) { self.value = value }
}

@Observable
@MainActor
final class WeatherViewModel {
    private static var instances: [WeakPlacesModel] = []
    /// 表示するページ(先頭: 現在地または前回の地点、以降: マイシティ)
    private(set) var pages: [SavedPlace] = []
    /// 現在表示中のページ(SavedPlace.id)
    var selectionID: String = SavedPlace.fallback.id

    private(set) var bundles: [String: WeatherBundle] = [:]
    /// 起動時にディスクから表示した天気。通信成功後は通常表示に戻す。
    private(set) var cachedBundleIDs: Set<String> = []
    private(set) var cachedWeatherDeadlines: [String: Date] = [:]
    private(set) var cachedWeatherSavedAt: [String: Date] = [:]
    private var cachedDisplayRevision = 0
    private(set) var loadingIDs: Set<String> = []
    /// 直近の取得に失敗した地点 → エラーメッセージ(キャッシュがあれば表示は継続する)
    private(set) var errors: [String: String] = [:]

    private(set) var needsPrimaryLocation = false
    private(set) var savedPlaces: [SavedPlace] = []
    private(set) var savedPlacesError: String?
    private(set) var units: UnitSystem
    private(set) var rainAlertsEnabled: Bool
    private(set) var morningAlertsEnabled: Bool
    private(set) var streakRemindersEnabled: Bool
    /// 今日の空玉がはじめて記録された瞬間のイベント(お祝いトースト用)
    private(set) var lastOrbEvent: OrbRecordResult?
    private(set) var orbWaiting: OrbWaitingSnapshot?
    /// ホーム地点が現在地か、利用者が明示的に選んだ都市か。
    /// `nil` はこの設定がまだ無かった旧バージョンからの移行状態。
    private(set) var primaryLocationMode: PrimaryLocationMode?
    /// オンボーディングや地点選択シートに表示する、直近の測位エラー。
    private(set) var locationSelectionError: String?

    private var primaryPlace: SavedPlace
    private(set) var showsLastKnownLocation = false
    private var lastLocationAttempt: ContinuousClock.Instant?
    private(set) var refreshingLocation = false
    private(set) var locationCheckedAt: Date?
    private(set) var movedAt: Date?
    let rainPlan: RainAlertPlan
    private var primaryPlaceRevision = UUID()
    private var requestTokens: [String: UUID] = [:]
    private var cacheSaveTask: Task<Void, Never>?
    private var cacheLoadTask: Task<[String: WeatherBundle], Never>?
    private let weatherService: WeatherService
    private let locationService = LocationService()
    private let cache: WeatherCache
    private let notifications = NotificationService()
    private let updateHomeAlerts: (WeatherBundle?, String) -> Void
    #if DEBUG
    private var isolatedWeatherQA = false
    private var isolatedSnapshotLoader: ((SavedPlace) -> WeatherSnapshotCache.Snapshot?)?
    var qaResolveLocation: (() async throws -> SavedPlace)?
    private(set) var qaEnsureLoadedCalls = 0
    #endif

    private static let placesKey = "aurora.savedPlaces"
    private static let rainAlertsKey = "aurora.rainAlerts"
    private static let morningAlertsKey = "aurora.morningAlerts"
    private static let streakRemindersKey = "aurora.streakReminders"

    init() {
        rainPlan = .shared
        weatherService = WeatherService()
        cache = WeatherCache()
        updateHomeAlerts = { weather, name in
            RainAlertPlan.shared.updateMorning(weather, placeName: name)
        }
        let locationPreference = SharedStore.primaryLocationPreference()
        let availablePlace = locationPreference?.place ?? SharedStore.lastPlaceIfAvailable()
        needsPrimaryLocation = availablePlace == nil
        primaryPlace = availablePlace ?? SavedPlace(
            name: String(localized: "地点を設定"), detail: "",
            latitude: SavedPlace.fallback.latitude, longitude: SavedPlace.fallback.longitude,
            isCurrentLocation: true
        )
        showsLastKnownLocation = availablePlace?.isCurrentLocation == true
        primaryLocationMode = locationPreference?.mode
        rainAlertsEnabled = UserDefaults.standard.bool(forKey: Self.rainAlertsKey)
        morningAlertsEnabled = UserDefaults.standard.bool(forKey: Self.morningAlertsKey)
        streakRemindersEnabled = UserDefaults.standard.bool(forKey: Self.streakRemindersKey)
        units = SharedStore.units()
        if let data = UserDefaults.standard.data(forKey: Self.placesKey),
           let stored = try? JSONDecoder().decode([SavedPlace].self, from: data) {
            savedPlaces = stored
        }
        selectionID = primaryPlace.id
        if needsPrimaryLocation {
            errors[primaryPlace.id] = String(localized: "都市を選ぶか、現在地を設定してください。")
        }
        rebuildPages()
        Self.instances.removeAll { $0.value == nil }
        Self.instances.append(WeakPlacesModel(self))
        // キャッシュ読み込みはディスクI/Oなので起動をブロックしないよう非同期に
        let weatherCache = cache
        let loadTask = Task { await weatherCache.load() }
        cacheLoadTask = loadTask
        Task { @MainActor in
            let cached = await loadTask.value
            for (key, value) in cached where bundles[key] == nil {
                bundles[key] = value
                cachedBundleIDs.insert(key)
            }
        }
    }

    #if DEBUG
    var isIsolatedForQA: Bool { isolatedWeatherQA }

    /// Only for model tests. It does not read or write user preferences, App Group,
    /// notifications, widget state, watch synchronization or orb storage.
    init(qaPlace: SavedPlace, service: WeatherService, cache: WeatherCache,
         cached: WeatherBundle? = nil, snapshot: WeatherBundle? = nil,
         snapshotLoader: ((SavedPlace) -> WeatherSnapshotCache.Snapshot?)? = nil,
         initialFresh: WeatherBundle? = nil, additionalPlaces: [SavedPlace] = [],
         initialWaiting: OrbWaitingPresentation? = nil,
         updateHomeAlerts: @escaping (WeatherBundle?, String) -> Void = { _, _ in }) {
        self.rainPlan = RainAlertPlan()
        self.weatherService = service
        self.updateHomeAlerts = updateHomeAlerts
        self.cache = cache
        self.primaryPlace = qaPlace
        self.primaryLocationMode = qaPlace.isCurrentLocation ? .currentLocation : .selectedCity
        self.savedPlaces = additionalPlaces
        self.units = .celsius
        self.rainAlertsEnabled = false
        self.morningAlertsEnabled = false
        self.streakRemindersEnabled = false
        self.selectionID = qaPlace.id
        self.pages = [qaPlace] + additionalPlaces
        self.isolatedWeatherQA = true
        if let initialWaiting {
            self.orbWaiting = OrbWaitingSnapshot(presentation: initialWaiting, primaryPlaceID: qaPlace.id, now: .now)
        }
        self.isolatedSnapshotLoader = snapshotLoader ?? { selected in
            snapshot.map { WeatherSnapshotCache.Snapshot(place: selected, weather: $0, savedAt: .now) }
        }
        if let cached {
            bundles[qaPlace.id] = cached
            cachedBundleIDs.insert(qaPlace.id)
        } else if let initialFresh {
            bundles[qaPlace.id] = initialFresh
        }
        self.cacheLoadTask = Task { await cache.load() }
    }

    func qaEnableRainAlerts() {
        precondition(isolatedWeatherQA)
        rainAlertsEnabled = true
        rainPlan.update(recentWeather(for: primaryPlace.id), placeName: primaryPlace.name)
    }

    func qaWaitForWeatherCacheSave() async { await cacheSaveTask?.value }
    var qaCachedDisplayRevision: Int { cachedDisplayRevision }
    func qaReplaceFreshWeather(_ weather: WeatherBundle) {
        precondition(isolatedWeatherQA && !cachedBundleIDs.contains(selectionID))
        bundles[selectionID] = weather
    }
    func qaSetPrimaryPlace(_ place: SavedPlace) {
        precondition(isolatedWeatherQA)
        setPrimaryPlace(place, mode: place.isCurrentLocation ? .currentLocation : .selectedCity)
    }
    #endif

    // MARK: - 現在ページの便宜プロパティ

    /// 背景や壁紙など、現在の天気として使えるデータだけを返す。
    var currentBundle: WeatherBundle? { backgroundBundle }
    /// 期限切れの保存データから現在の空模様を推測しない。
    var backgroundBundle: WeatherBundle? {
        let _ = cachedDisplayRevision
        return backgroundBundle(at: Date())
    }

    func backgroundBundle(at now: Date) -> WeatherBundle? {
        guard let weather = bundles[selectionID],
              weather.canDisplay(at: now, deadline: cachedWeatherDeadlines[selectionID],
                                 savedAt: cachedWeatherSavedAt[selectionID]) else { return nil }
        return weather
    }

    func refreshCachedDisplay() { cachedDisplayRevision += 1 }
    var currentKind: WeatherKind { currentBundle?.kind ?? .partlyCloudy }
    var currentIsDay: Bool { currentBundle?.isDay ?? true }

    // MARK: - 読み込み

    func loadInitial() async {
        let preference = primaryLocationMode.map {
            PrimaryLocationPreference(mode: $0, place: primaryPlace)
        }
        // 明示的に都市をホームへ選んだ場合は、以後の起動で測位結果に上書きしない。
        // 設定が無い旧版利用者だけは互換性のため従来どおり現在地を一度試す。
        // 測位中に選ばれたホームや閲覧先を、後着した現在地で戻さない。
        let revision = primaryPlaceRevision
        let selectionAtStart = selectionID
        if SharedStore.shouldResolveCurrentLocation(for: preference), !refreshingLocation {
            refreshingLocation = true
            defer { refreshingLocation = false }
            let located = try? await resolveCurrentLocation()
            if primaryPlaceRevision == revision, sharedHomeMatches {
                if let located, !Task.isCancelled {
                    setPrimaryPlace(located, mode: .currentLocation, select: selectionID == selectionAtStart, automatic: true)
                } else {
                    locationUnavailable()
                }
            }
        }
        await ensureLoaded(selectionID, force: true)

        // 残りのページは裏で先読みしておく
        for page in pages where page.id != selectionID {
            let id = page.id
            Task { await self.ensureLoaded(id) }
        }
    }

    /// 起動直後のactiveや許可ダイアログからの復帰とは区別して呼ぶ。
    func refreshAfterBackground(now: ContinuousClock.Instant = .now) async {
        await refreshPage(selectionID, manual: false, now: now)
    }

    func pullToRefresh(_ id: String) async {
        await refreshPage(id, manual: true, now: .now)
    }

    private func refreshPage(_ id: String, manual: Bool, now: ContinuousClock.Instant) async {
        guard !Task.isCancelled, selectionID == id else { return }
        // 測位の間隔と天気の再取得間隔は別。近くの同じ街なら既存の予報を使える。
        let due = lastLocationAttempt.map { $0.duration(to: now) >= .seconds(900) } ?? true
        // 移行前の地点は自動測位の対象を広げず、明示的な再確認だけを受け付ける。
        if primaryPlace.isCurrentLocation, !needsPrimaryLocation, id == primaryPlace.id,
           primaryLocationMode == .currentLocation || (manual && primaryLocationMode == nil) {
            guard !refreshingLocation else { return }
            if manual || due {
                refreshingLocation = true
                defer { refreshingLocation = false }
                lastLocationAttempt = now
                // 測位が中断されても、前の地点を確認済みの現在地として表示しない。
                showsLastKnownLocation = true
                let revision = primaryPlaceRevision
                let located = try? await resolveCurrentLocation(allowPermissionRequest: false)
                guard primaryPlaceRevision == revision, sharedHomeMatches else { return }
                guard !Task.isCancelled, selectionID == id else {
                    locationUnavailable()
                    return
                }
                if let located {
                    setPrimaryPlace(located, mode: .currentLocation, select: false, automatic: true)
                } else {
                    locationUnavailable()
                }
            }
        }
        await ensureLoaded(id, force: manual)
    }

    private func locationUnavailable() {
        guard primaryPlace.isCurrentLocation, sharedHomeMatches else { return }
        showsLastKnownLocation = true
        movedAt = nil
        rainPlan.pause()
    }

    func rainWindow(for id: String, now: Date) -> RainAlertPlan.Window? {
        guard rainAlertsEnabled, id == primaryPlace.id, !cachedBundleIDs.contains(id),
              !showsLastKnownLocation, let window = rainPlan.window, now < window.end else { return nil }
        return window
    }

    private func recentWeather(for id: String, now: Date = .now) -> WeatherBundle? {
        guard let weather = bundles[id], errors[id] == nil,
              now.timeIntervalSince(weather.fetchedAt) < 1800,
              WeatherService.hasAcceptableCurrentTime(weather.fetchedAt, relativeTo: now) else { return nil }
        return weather
    }

    /// 指定ページのデータを(未取得または30分以上古い場合に)取得する
    func ensureLoaded(_ id: String, force: Bool = false) async {
        #if DEBUG
        if isolatedWeatherQA { qaEnsureLoadedCalls += 1 }
        #endif
        guard !(needsPrimaryLocation && id == primaryPlace.id) else { return }
        guard let place = pages.first(where: { $0.id == id }) else { return }
        if !force, recentWeather(for: id) != nil { return }
        guard !loadingIDs.contains(id) else { return }
        let token = UUID()
        requestTokens[id] = token
        loadingIDs.insert(id)
        defer {
            if requestTokens[id] == token {
                requestTokens[id] = nil
                loadingIDs.remove(id)
            }
        }

        do {
            let bundle = try await weatherService.fetch(latitude: place.latitude, longitude: place.longitude, includeYesterday: true)
            guard isCurrentRequest(token, for: place) else { return }
            bundles[id] = bundle
            cachedBundleIDs.remove(id)
            cachedWeatherDeadlines[id] = nil
            cachedWeatherSavedAt[id] = nil
            errors[id] = nil
            // 表示中の地点ぶんだけ残す(削除した地点のデータが残り続けないように)
            let keep = Set(pages.map(\.id))
            let snapshot = bundles
            let previousSave = cacheSaveTask
            let weatherCache = cache
            let loadTask = cacheLoadTask
            // 古いスナップショットが新しい取得結果を上書きしないよう、確定順に保存する。
            cacheSaveTask = Task {
                await previousSave?.value
                // 起動時の読み込みが反映される前でも、未取得地点の保存済みデータを保つ。
                let cached = await loadTask?.value ?? [:]
                var merged = cached.filter { keep.contains($0.key) }
                merged.merge(snapshot) { _, new in new }
                await weatherCache.save(merged, keeping: keep)
            }
            if id == primaryPlace.id && sharedHomeMatches {
                let currentPrimary = primaryPlace
                if !showsLastKnownLocation && !rainPlan.paused {
                    updateHomeAlerts(bundle, currentPrimary.name)
                }
                if rainAlertsEnabled && !showsLastKnownLocation {
                    rainPlan.update(bundle, placeName: currentPrimary.name)
                }
                #if DEBUG
                if isolatedWeatherQA { return }
                #endif
                // Widget/Watch が次の通信失敗時にも同じホーム地点を表示できるよう、
                // 本体で取得できた時点で共有スナップショットも更新する。
                WeatherSnapshotCache.save(bundle, for: currentPrimary)
                if let primaryLocationMode {
                    SharedStore.refreshPrimaryLocation(currentPrimary, mode: primaryLocationMode)
                } else {
                    // 設定キーを持たない旧版利用者の互換経路。
                    SharedStore.refreshLastPlace(currentPrimary)
                }
                PhoneWatchSyncService.shared.sync(place: currentPrimary, units: units)
                // 今日の空玉を記録(利用者が選んだホーム地点だけがコレクションになる)。
                // 今日はじめての記録ならお祝いトーストを出し、ウィジェットにも反映する
                let recordingDate = Date()
                let outcome = OrbStore.shared.recordToday(
                    from: bundle,
                    placeName: currentPrimary.name,
                    latitude: currentPrimary.latitude,
                    now: recordingDate
                )
                // Refresh only after the shared orb JSON has been saved, including when waiting.
                WidgetCenter.shared.reloadAllTimelines()
                let feedback = OrbRecordingFeedback(outcome: outcome, streakRemindersEnabled: streakRemindersEnabled)
                lastOrbEvent = feedback.event
                orbWaiting = feedback.waiting.map {
                    OrbWaitingSnapshot(presentation: $0, primaryPlaceID: currentPrimary.id, now: recordingDate)
                }
                if let streak = feedback.reminderStreak {
                    notifications.scheduleStreakReminder(streak: streak)
                }
            }
        } catch {
            guard isCurrentRequest(token, for: place) else { return }
            // 現在条件として古すぎる値は残さない。ホーム地点なら座標照合済みの
            // 共有キャッシュを使い、旅行後に以前の街の天気を出さない。
            if let existing = bundles[id],
               Date().timeIntervalSince(existing.fetchedAt) > WeatherSnapshotCache.maximumAge
                || !WeatherService.hasAcceptableCurrentTime(existing.fetchedAt, relativeTo: Date())
                || (cachedWeatherDeadlines[id].map { Date() >= $0 } ?? false)
                || (cachedWeatherSavedAt[id].map { Date() < $0 } ?? false) {
                clearDisplayedWeather(for: id)
            }
            if bundles[id] == nil,
               id == primaryPlace.id,
               let cached = cachedSnapshot(for: place) {
                bundles[id] = cached.weather
                cachedWeatherDeadlines[id] = cached.displayDeadline
                cachedWeatherSavedAt[id] = cached.savedAt
                cachedBundleIDs.insert(id)
            }
            if bundles[id] != nil { cachedBundleIDs.insert(id) }
            errors[id] = error.soradamaMessage
        }
    }

    /// 別の画面がホームを変更済みなら、旧地点の取得結果で通知や共有先を戻さない。
    private var sharedHomeMatches: Bool {
        #if DEBUG
        if isolatedWeatherQA { return true }
        #endif
        guard let stored = SharedStore.primaryLocationPreference() else { return true }
        return stored.mode == primaryLocationMode && stored.place.id == primaryPlace.id
            && stored.place.latitude == primaryPlace.latitude && stored.place.longitude == primaryPlace.longitude
    }

    private func cachedSnapshot(for place: SavedPlace) -> WeatherSnapshotCache.Snapshot? {
        #if DEBUG
        if isolatedWeatherQA { return isolatedSnapshotLoader?(place) }
        #endif
        return WeatherSnapshotCache.loadSnapshot(for: place)
    }

    private func clearDisplayedWeather(for id: String) {
        bundles[id] = nil
        cachedBundleIDs.remove(id)
        cachedWeatherDeadlines[id] = nil
        cachedWeatherSavedAt[id] = nil
        errors[id] = nil
    }

    private func isCurrentRequest(_ token: UUID, for place: SavedPlace) -> Bool {
        requestTokens[place.id] == token && pages.contains {
            $0.id == place.id && $0.latitude == place.latitude && $0.longitude == place.longitude
        }
    }

    /// 検索結果から地点を選択(未保存ならマイシティへ追加してからページ移動)。
    /// 通常の都市閲覧ではホーム地点を変えず、通知・Widget・空玉への意図しない影響を防ぐ。
    @discardableResult
    func selectSearched(_ place: SavedPlace) async -> Bool {
        #if DEBUG
        if isolatedWeatherQA { return false }
        #endif
        if place.id != primaryPlace.id, !save(place: place) { return false }
        selectionID = place.id
        Haptics.selection()
        await ensureLoaded(place.id)
        return true
    }

    /// オンボーディングで選んだ都市をホーム地点として保存する。
    /// 空玉・通知・Widget はすべてこの地点を使う。
    @discardableResult
    func selectPrimaryCity(_ place: SavedPlace) async -> Bool {
        #if DEBUG
        if isolatedWeatherQA { return false }
        #endif
        guard save(place: place) else { return false }
        setPrimaryPlace(place, mode: .selectedCity)
        locationSelectionError = nil
        Haptics.selection()
        // 地点の確定と永続化は通信を待たずに完了させる。
        // 圏外でもオンボーディングを抜けられ、天気はメイン画面で再試行できる。
        Task { await self.ensureLoaded(place.id) }
        return true
    }

    /// 現在地をホームへ戻す。成功したときだけ選択モードも更新する。
    @discardableResult
    func useCurrentLocation() async -> Bool {
        #if DEBUG
        if isolatedWeatherQA { return false }
        #endif
        let revision = primaryPlaceRevision
        return await LocationSelectionOperation.perform(
            resolve: { try await self.resolveCurrentLocation() },
            shouldCommit: { self.primaryPlaceRevision == revision },
            commit: { located in
                self.setPrimaryPlace(located, mode: .currentLocation)
                self.locationSelectionError = nil
                Task { await self.ensureLoaded(located.id, force: true) }
            },
            reportError: { error in
                guard self.primaryPlaceRevision == revision else { return }
                self.locationUnavailable()
                self.locationSelectionError = error.soradamaMessage
            }
        )
    }

    private func resolveCurrentLocation(allowPermissionRequest: Bool = true) async throws -> SavedPlace {
        try Task.checkCancellation()
        if allowPermissionRequest { lastLocationAttempt = .now }
        #if DEBUG
        if isolatedWeatherQA {
            guard let qaResolveLocation else { throw LocationError.unavailable }
            return try await qaResolveLocation()
        }
        #endif
        let location = try await locationService.currentLocation(allowPermissionRequest: allowPermissionRequest)
        // 測位待ちで画面を閉じた場合、地点名を得るための追加取得も開始しない。
        try Task.checkCancellation()
        var name = String(localized: "現在地")
        var detail = ""
        if let placemark = try? await CLGeocoderBox.reverseGeocode(location) {
            name = placemark.locality
                ?? placemark.administrativeArea
                ?? String(localized: "現在地")
            detail = placemark.country ?? ""
        }
        try Task.checkCancellation()
        return SavedPlace(
            name: name,
            detail: detail,
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            isCurrentLocation: true
        )
    }

    /// ホーム地点・選択モード・Widget互換用地点を、読み込みより先に確定する。
    /// 通信に失敗しても次回起動で利用者の選択が失われない。
    private func setPrimaryPlace(_ place: SavedPlace, mode: PrimaryLocationMode, select: Bool = true, automatic: Bool = false) {
        primaryPlaceRevision = UUID()
        let moved = primaryPlace.latitude != place.latitude || primaryPlace.longitude != place.longitude
        let changedTown = moved && (primaryPlace.name != place.name || primaryPlace.detail != place.detail)
        let homeChanged = primaryPlace.id != place.id || (primaryPlace.isCurrentLocation &&
            ((automatic && changedTown) || !WeatherSnapshotCache.locationsAreNearby(primaryPlace, place)))
        if primaryPlace.isCurrentLocation && (primaryPlace.id != place.id || moved) {
            requestTokens[primaryPlace.id] = nil
            loadingIDs.remove(primaryPlace.id)
        }
        let hadLocation = !needsPrimaryLocation
        if needsPrimaryLocation || (primaryPlace.isCurrentLocation && homeChanged) {
            // 現在地はどの街でも同じID。固定都市に切り替える時点で旧地点分を手放し、
            // 戻った先が圏外なら座標照合を通った共有キャッシュだけを使う。
            clearDisplayedWeather(for: primaryPlace.id)
            needsPrimaryLocation = false
        }
        if primaryPlace.id != place.id || moved {
            orbWaiting = nil
            lastOrbEvent = nil
        }
        let resuming = rainPlan.paused
        rainPlan.confirmLocation()
        locationCheckedAt = place.isCurrentLocation ? Date() : nil
        movedAt = automatic && primaryPlace.isCurrentLocation && hadLocation && homeChanged ? locationCheckedAt : nil
        showsLastKnownLocation = false
        primaryPlace = place
        primaryLocationMode = mode
        if homeChanged || resuming {
            // 閲覧したばかりの都市は再取得が省略される。新しい予報がなければ
            // 旧ホームの予約だけを取り消し、次の取得成功時に予約し直す。
            let recent = cachedBundleIDs.contains(place.id) ? nil : recentWeather(for: place.id)
            updateHomeAlerts(recent, place.name)
            if rainAlertsEnabled {
                rainPlan.cancel()
                if let recent { rainPlan.update(recent, placeName: place.name) }
            }
        }
        #if DEBUG
        if isolatedWeatherQA {
            rebuildPages()
            if select || !pages.contains(where: { $0.id == selectionID }) { selectionID = place.id }
            return
        }
        #endif
        if automatic {
            SharedStore.refreshPrimaryLocation(place, mode: mode)
        } else {
            SharedStore.savePrimaryLocation(place, mode: mode)
        }
        PhoneWatchSyncService.shared.sync(place: place, units: units)
        rebuildPages()
        if select || !pages.contains(where: { $0.id == selectionID }) {
            selectionID = place.id
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - 保存地点

    func clearSavedPlacesError() { savedPlacesError = nil }

    private func latestSavedPlaces() -> [SavedPlace]? {
        let defaults = UserDefaults.standard
        guard let value = defaults.object(forKey: Self.placesKey) else { return [] }
        guard let data = value as? Data,
              let places = try? JSONDecoder().decode([SavedPlace].self, from: data) else {
            savedPlacesError = String(localized: "保存済みの地点を読み込めません。データを守るため、変更しませんでした。")
            return nil
        }
        return places
    }

    @discardableResult
    func save(place newPlace: SavedPlace) -> Bool {
        #if DEBUG
        if isolatedWeatherQA { return false }
        #endif
        guard var latest = latestSavedPlaces() else { return false }
        if !latest.contains(where: { $0.id == newPlace.id }) { latest.append(newPlace) }
        return commitSavedPlaces(latest)
    }

    @discardableResult
    func removePlaces(at offsets: IndexSet) -> Bool {
        #if DEBUG
        if isolatedWeatherQA { return false }
        #endif
        guard offsets.allSatisfy({ savedPlaces.indices.contains($0) }) else {
            savedPlacesError = String(localized: "地点一覧が更新されました。内容を確認して、もう一度お試しください。")
            return false
        }
        guard let latest = latestSavedPlaces() else { return false }
        guard latest == savedPlaces else {
            receiveSavedPlaces(latest)
            savedPlacesError = String(localized: "地点一覧が更新されました。内容を確認して、もう一度お試しください。")
            return false
        }
        var next = latest
        next.remove(atOffsets: offsets)
        return commitSavedPlaces(next)
    }

    private func rebuildPages() {
        var result = [primaryPlace]
        for place in savedPlaces where place.id != primaryPlace.id {
            result.append(place)
        }
        pages = result
    }

    private func commitSavedPlaces(_ places: [SavedPlace]) -> Bool {
        guard let data = try? JSONEncoder().encode(places) else {
            savedPlacesError = String(localized: "地点を保存できませんでした。もう一度お試しください。")
            return false
        }
        UserDefaults.standard.set(data, forKey: Self.placesKey)
        savedPlacesError = nil
        Self.instances.removeAll { $0.value == nil }
        for entry in Self.instances { entry.value?.receiveSavedPlaces(places) }
        return true
    }

    private func receiveSavedPlaces(_ places: [SavedPlace]) {
        let before = Set(pages.map(\.id))
        savedPlaces = places
        rebuildPages()
        let after = Set(pages.map(\.id))
        for id in before.subtracting(after) {
            requestTokens[id] = nil
            loadingIDs.remove(id)
        }
        if !after.contains(selectionID) { selectionID = primaryPlace.id }
    }

    // MARK: - 雨の通知

    func setRainAlerts(_ enabled: Bool) async {
        #if DEBUG
        if isolatedWeatherQA { return }
        #endif
        if enabled {
            let granted = await notifications.requestAuthorization()
            rainAlertsEnabled = granted
            UserDefaults.standard.set(granted, forKey: Self.rainAlertsKey)
            if granted, sharedHomeMatches, !showsLastKnownLocation, !cachedBundleIDs.contains(primaryPlace.id) {
                rainPlan.update(recentWeather(for: primaryPlace.id), placeName: primaryPlace.name)
            }
        } else {
            rainAlertsEnabled = false
            UserDefaults.standard.set(false, forKey: Self.rainAlertsKey)
            rainPlan.cancel()
        }
    }

    func setMorningAlerts(_ enabled: Bool) async {
        #if DEBUG
        if isolatedWeatherQA { return }
        #endif
        if enabled {
            let granted = await notifications.requestAuthorization()
            morningAlertsEnabled = granted
        } else {
            morningAlertsEnabled = false
        }
        UserDefaults.standard.set(morningAlertsEnabled, forKey: Self.morningAlertsKey)
        guard morningAlertsEnabled else {
            notifications.cancelMorningUmbrella()
            return
        }
        guard sharedHomeMatches else { return }
        let usable = !showsLastKnownLocation && !needsPrimaryLocation && !cachedBundleIDs.contains(primaryPlace.id)
        updateHomeAlerts(usable ? recentWeather(for: primaryPlace.id) : nil, primaryPlace.name)
    }

    func setStreakReminders(_ enabled: Bool) async {
        #if DEBUG
        if isolatedWeatherQA { return }
        #endif
        if enabled {
            let granted = await notifications.requestAuthorization()
            streakRemindersEnabled = granted
            if granted {
                notifications.scheduleStreakReminder(streak: OrbStore.shared.streak)
            }
        } else {
            streakRemindersEnabled = false
            notifications.cancelStreakReminder()
        }
        UserDefaults.standard.set(streakRemindersEnabled, forKey: Self.streakRemindersKey)
    }

    // MARK: - 表示設定

    /// 気温の単位を変更して保存する(次回起動時も維持される)。
    /// ウィジェットや Watch にも同じ単位を反映させるため App Group にも書き込み、
    /// ウィジェットのタイムラインを再読み込みさせる。
    func setUnits(_ newUnits: UnitSystem) {
        guard newUnits != units else { return }
        units = newUnits
        #if DEBUG
        if isolatedWeatherQA { return }
        #endif
        SharedStore.saveUnits(newUnits)
        rainPlan.refreshMorningUnits(newUnits) { [weak self] in
            guard let self, self.morningAlertsEnabled, self.units == newUnits, self.sharedHomeMatches,
                  !self.needsPrimaryLocation, !self.showsLastKnownLocation, !self.refreshingLocation,
                  !self.cachedBundleIDs.contains(self.primaryPlace.id), self.errors[self.primaryPlace.id] == nil,
                  let weather = self.bundles[self.primaryPlace.id] else { return nil }
            return (weather, self.primaryPlace.name)
        }
        PhoneWatchSyncService.shared.sync(place: primaryPlace, units: newUnits)
        WidgetCenter.shared.reloadAllTimelines()
        Haptics.selection()
    }

    // MARK: - 表示用フォーマット

    func degrees(_ celsius: Double) -> String {
        units.degrees(celsius)
    }
}

// MARK: - 逆ジオコーディング(名前解決)

enum CLGeocoderBox {
    static func reverseGeocode(_ location: CLLocation) async throws -> CLPlacemark? {
        let geocoder = CLGeocoder()
        let placemarks = try await geocoder.reverseGeocodeLocation(location, preferredLocale: Locale.current)
        return placemarks.first
    }
}
