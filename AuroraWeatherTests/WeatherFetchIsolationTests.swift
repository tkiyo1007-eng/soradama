import Foundation
import Testing
@testable import AuroraWeather

/// URLSession is confined to an ephemeral, intercepted session; no real request or user storage is used.
private final class SyntheticWeatherProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var future = false
    nonisolated(unsafe) private static var old = false
    nonisolated(unsafe) private static var offline = false
    nonisolated(unsafe) private static var invalidTimeZone = false
    nonisolated(unsafe) private static var primaryRequests = 0
    nonisolated(unsafe) private static var yesterdayRequests = 0
    nonisolated(unsafe) private static var holdZeroLatitude = false
    nonisolated(unsafe) private static var pending: (SyntheticWeatherProtocol, URL, Data)?

    static func holdZeroLatitudeResponse() {
        lock.lock(); defer { lock.unlock() }
        holdZeroLatitude = true
    }

    static func hasPendingResponse() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return pending != nil
    }

    static func releasePendingResponse() {
        lock.lock()
        let held = pending
        pending = nil
        lock.unlock()
        if let (request, url, data) = held { request.respond(url: url, data: data) }
    }

    static func failPendingResponse() {
        lock.lock()
        let held = pending
        pending = nil
        lock.unlock()
        if let (request, _, _) = held {
            request.client?.urlProtocol(request, didFailWithError: URLError(.timedOut))
        }
    }

    static func setFuture(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        future = value
    }

    static func setOld(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        old = value
    }

    static func setOffline(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        offline = value
    }

    static func setInvalidTimeZone(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        invalidTimeZone = value
    }

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        future = false
        old = false
        offline = false
        invalidTimeZone = false
        primaryRequests = 0
        yesterdayRequests = 0
        holdZeroLatitude = false
        pending = nil
    }

    static func pastDayCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return yesterdayRequests
    }

    static func requestCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return primaryRequests
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url,
              url.host == "api.open-meteo.com",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let primary = items.contains { $0.name == "current" }
        Self.lock.lock()
        let isFuture = Self.future
        let isOld = Self.old
        let isOffline = Self.offline
        let isInvalidTimeZone = Self.invalidTimeZone
        let holdZero = Self.holdZeroLatitude
        if primary { Self.primaryRequests += 1 }
        if items.contains(where: { $0.name == "past_days" && $0.value == "1" }) { Self.yesterdayRequests += 1 }
        Self.lock.unlock()
        if isOffline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let target = Int(Date().timeIntervalSince1970) + (isFuture ? 7200 : (isOld ? -7 * 3600 : -900))
        let latitude = items.first { $0.name == "latitude" }?.value.flatMap(Double.init)
        let temperature = holdZero && latitude == 0 ? 10 : 20
        let json = primary ? """
        {"latitude":0,"longitude":0,"timezone":"\(isInvalidTimeZone ? "Invalid/Zone" : "UTC")",
         "current":{"time":\(target),"temperature_2m":\(temperature),"relative_humidity_2m":50,"apparent_temperature":19,"is_day":1,"precipitation":0,"weather_code":0,"wind_speed_10m":3,"wind_direction_10m":0,"pressure_msl":1013},
         "hourly":{"time":[],"temperature_2m":[],"weather_code":[]},
         "daily":{"time":[],"weather_code":[],"temperature_2m_max":[],"temperature_2m_min":[],"sunrise":[],"sunset":[]}}
        """ : """
        {"hourly":{"time":[]},"daily":{"time":[]}}
        """
        let data = Data(json.utf8)
        if holdZero && primary && latitude == 0 {
            Self.lock.lock()
            Self.pending = (self, url, data)
            Self.lock.unlock()
            return
        }
        respond(url: url, data: data)
    }

    private func respond(url: URL, data: Data) {
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct WeatherFetchIsolationTests {
    @Test("7時間前の応答を拒否し保存済み天気を保持して正常な応答で回復")
    @MainActor func oldResponsePreservesCachedWeatherAndRecovers() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-old-response-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let cache = WeatherCache(fileURL: folder.appendingPathComponent("weather.json"))
        let place = SavedPlace(name: "Synthetic", detail: "", latitude: 35.68, longitude: 139.76)
        let saved = savedBundle()
        await cache.save([place.id: saved], keeping: [place.id])
        #expect(await cache.load()[place.id]?.temperature == 12)
        let model = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: cache, cached: saved)
        SyntheticWeatherProtocol.reset()
        SyntheticWeatherProtocol.setOld(true)
        await model.ensureLoaded(place.id, force: true)
        await model.qaWaitForWeatherCacheSave()
        #expect(model.bundles[place.id]?.temperature == 12)
        #expect(model.cachedBundleIDs.contains(place.id))
        #expect(model.errors[place.id] == WeatherServiceError.outdatedCurrentWeather.soradamaMessage)
        #expect(await cache.load()[place.id]?.temperature == 12)
        SyntheticWeatherProtocol.setOld(false)
        await model.ensureLoaded(place.id, force: true)
        await model.qaWaitForWeatherCacheSave()
        #expect(model.bundles[place.id]?.temperature == 20)
        #expect(!model.cachedBundleIDs.contains(place.id))
        #expect(model.errors[place.id] == nil)
        #expect(await cache.load()[place.id]?.temperature == 20)
    }
    @Test("保存済み天気がない場合は古い応答を表示せず再試行できる")
    @MainActor func oldResponseWithoutCacheThenRecovers() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-old-empty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        SyntheticWeatherProtocol.reset()
        let cache = WeatherCache(fileURL: folder.appendingPathComponent("weather.json"))
        let place = SavedPlace(name: "Synthetic", detail: "", latitude: 0, longitude: 0)
        let model = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: cache)
        SyntheticWeatherProtocol.setOld(true)
        await model.ensureLoaded(place.id, force: true)
        #expect(model.bundles[place.id] == nil)
        #expect(model.errors[place.id] == WeatherServiceError.outdatedCurrentWeather.soradamaMessage)
        #expect(await cache.load()[place.id] == nil)
        SyntheticWeatherProtocol.setOld(false)
        await model.ensureLoaded(place.id, force: true)
        #expect(model.bundles[place.id]?.temperature == 20)
        #expect(model.errors[place.id] == nil)
    }
    @Test("隔離モデルの地点確定と現在地取得は保存や通信を開始しない")
    @MainActor func isolatedModelRejectsLocationChanges() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-location-guard-\(UUID().uuidString).json")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        SyntheticWeatherProtocol.reset()
        let original = SavedPlace(name: "QA", detail: "", latitude: 0, longitude: 0)
        let other = SavedPlace(name: "Other QA", detail: "", latitude: 1, longitude: 1)
        let model = WeatherViewModel(qaPlace: original, service: WeatherService(session: session), cache: WeatherCache(fileURL: file))
        #expect(await !model.selectPrimaryCity(other))
        #expect(await !model.selectSearched(other))
        #expect(!model.save(place: other))
        #expect(!model.removePlaces(at: IndexSet()))
        #expect(await !model.useCurrentLocation())
        await model.setRainAlerts(true)
        await model.setMorningAlerts(true)
        await model.setStreakReminders(true)
        #expect(!model.rainAlertsEnabled && !model.morningAlertsEnabled && !model.streakRemindersEnabled)
        model.setUnits(.fahrenheit)
        #expect(model.units == .fahrenheit)
        #expect(model.pages == [original])
        #expect(model.selectionID == original.id)
        #expect(SyntheticWeatherProtocol.requestCount() == 0)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
    @Test("取得経路で未来時刻を拒否し、再取得時の正常データを採用する")
    func futureThenValidResponseForGlobalAndJapaneseModels() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let service = WeatherService(session: session)
        SyntheticWeatherProtocol.reset()
        for (latitude, longitude) in [(0.0, 0.0), (35.68, 139.76)] {
            SyntheticWeatherProtocol.setFuture(true)
            do {
                _ = try await service.fetch(latitude: latitude, longitude: longitude)
                Issue.record("大きく未来の天気を採用した")
            } catch {
                #expect((error as? WeatherServiceError) == .currentTimeMismatch)
            }
            SyntheticWeatherProtocol.setFuture(false)
            let fresh = try await service.fetch(latitude: latitude, longitude: longitude)
            #expect(fresh.temperature == 20)
            #expect(abs(fresh.fetchedAt.timeIntervalSinceNow + 900) < 10)
        }
        #expect(SyntheticWeatherProtocol.requestCount() == 4)
    }

    @Test("本体モデルは未来応答で保存済み天気を保ち、再試行後に通常表示へ戻る")
    @MainActor func viewModelRetainsCachedWeatherThenRecovers() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-model-qa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let cache = WeatherCache(fileURL: folder.appendingPathComponent("weather-cache.json"))
        let place = SavedPlace(name: "Synthetic City", detail: "", latitude: 35.68, longitude: 139.76)
        let saved = savedBundle()
        let model = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: cache, cached: saved)
        SyntheticWeatherProtocol.reset()
        SyntheticWeatherProtocol.setFuture(true)
        await model.ensureLoaded(place.id, force: true)
        #expect(model.bundles[place.id]?.temperature == 12)
        #expect(model.cachedBundleIDs.contains(place.id))
        #expect(model.errors[place.id] == WeatherServiceError.currentTimeMismatch.soradamaMessage)
        #expect(model.loadingIDs.isEmpty)
        #expect(model.pages == [place])

        SyntheticWeatherProtocol.setFuture(false)
        await model.ensureLoaded(place.id, force: true)
        await model.qaWaitForWeatherCacheSave()
        #expect(model.bundles[place.id]?.temperature == 20)
        #expect(!model.cachedBundleIDs.contains(place.id))
        #expect(model.errors[place.id] == nil)
        #expect(model.loadingIDs.isEmpty)
        #expect(model.pages == [place])
        #expect(await cache.load()[place.id]?.temperature == 20)

        let secondCache = WeatherCache(fileURL: folder.appendingPathComponent("fallback-cache.json"))
        let fallbackModel = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: secondCache, snapshot: saved)
        SyntheticWeatherProtocol.setFuture(true)
        await fallbackModel.ensureLoaded(place.id, force: true)
        #expect(fallbackModel.bundles[place.id]?.temperature == 12)
        #expect(fallbackModel.cachedBundleIDs.contains(place.id))
        #expect(fallbackModel.errors[place.id] != nil)
        #expect(fallbackModel.pages == [place])
    }

    @Test("地点時差が不正な応答は保存済み天気を保ち、保存値がなければエラーになる")
    @MainActor func invalidTimeZoneFallsBackThenRecovers() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-zone-qa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let place = SavedPlace(name: "Synthetic City", detail: "", latitude: 35.68, longitude: 139.76)
        let cache = WeatherCache(fileURL: folder.appendingPathComponent("cached.json"))
        let cached = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: cache, cached: savedBundle())
        let empty = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: WeatherCache(fileURL: folder.appendingPathComponent("empty.json")))
        SyntheticWeatherProtocol.reset()
        SyntheticWeatherProtocol.setInvalidTimeZone(true)
        await cached.ensureLoaded(place.id, force: true)
        #expect(cached.bundles[place.id]?.temperature == 12 && cached.cachedBundleIDs.contains(place.id))
        #expect(cached.errors[place.id] != nil)
        await empty.ensureLoaded(place.id, force: true)
        #expect(empty.bundles[place.id] == nil && empty.errors[place.id] != nil)
        SyntheticWeatherProtocol.setInvalidTimeZone(false)
        await cached.ensureLoaded(place.id, force: true)
        await cached.qaWaitForWeatherCacheSave()
        #expect(cached.bundles[place.id]?.temperature == 20 && cached.errors[place.id] == nil)
        #expect(!cached.cachedBundleIDs.contains(place.id))
        #expect(cached.pages == [place] && empty.pages == [place])
    }

    @Test("本体モデルは隔離した共有キャッシュの地点と対象時刻を検証して復元する")
    @MainActor func viewModelLoadsValidatedIsolatedSharedSnapshot() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-snapshot-qa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suiteName = "soradama.snapshot.qa.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suiteName))
        defer { store.removePersistentDomain(forName: suiteName) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let place = SavedPlace(name: "Synthetic City", detail: "", latitude: 35.68, longitude: 139.76)
        let other = SavedPlace(name: "Other City", detail: "", latitude: 34.69, longitude: 135.50)
        let now = Date()
        let loader: (SavedPlace) -> WeatherSnapshotCache.Snapshot? = { selected in
            WeatherSnapshotCache.load(place: selected, now: now, from: [store])
        }
        SyntheticWeatherProtocol.reset()
        SyntheticWeatherProtocol.setFuture(true)

        WeatherSnapshotCache.save(savedBundle(date: now.addingTimeInterval(-1800)), place: place, now: now, to: [store])
        let savedBytes = try #require(store.data(forKey: WeatherSnapshotCache.storageKey))
        let cache = WeatherCache(fileURL: folder.appendingPathComponent("valid.json"))
        let model = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: cache, snapshotLoader: loader)
        await model.ensureLoaded(place.id, force: true)
        #expect(model.bundles[place.id]?.temperature == 12)
        #expect(model.cachedBundleIDs.contains(place.id))
        #expect(model.errors[place.id] == WeatherServiceError.currentTimeMismatch.soradamaMessage)
        #expect(store.data(forKey: WeatherSnapshotCache.storageKey) == savedBytes)
        SyntheticWeatherProtocol.setFuture(false)
        await model.ensureLoaded(place.id, force: true)
        await model.qaWaitForWeatherCacheSave()
        #expect(model.bundles[place.id]?.temperature == 20)
        #expect(model.errors[place.id] == nil)
        #expect(!model.cachedBundleIDs.contains(place.id))
        #expect(store.data(forKey: WeatherSnapshotCache.storageKey) == savedBytes)

        // An accepted future-skewed target can be later than the save time.
        // The on-screen deadline must use the earlier save time without rewriting storage.
        let olderSave = now.addingTimeInterval(-WeatherSnapshotCache.maximumAge + 60)
        let laterTarget = olderSave.addingTimeInterval(600)
        WeatherSnapshotCache.save(savedBundle(date: laterTarget), place: place, now: olderSave, to: [store])
        let earlierBytes = try #require(store.data(forKey: WeatherSnapshotCache.storageKey))
        let deadlineCache = WeatherCache(fileURL: folder.appendingPathComponent("deadline.json"))
        let deadlineModel = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: deadlineCache, snapshotLoader: loader)
        SyntheticWeatherProtocol.setFuture(true)
        await deadlineModel.ensureLoaded(place.id, force: true)
        let deadline = try #require(deadlineModel.cachedWeatherDeadlines[place.id])
        let loadedWeather = try #require(deadlineModel.bundles[place.id])
        #expect(deadline == olderSave.addingTimeInterval(WeatherSnapshotCache.maximumAge))
        #expect(deadlineModel.cachedWeatherSavedAt[place.id] == olderSave)
        // A backward clock change may put the saved time in the future even
        // when the weather time is within the normal 30-minute tolerance.
        #expect(!loadedWeather.canDisplay(at: olderSave.addingTimeInterval(-1), deadline: deadline, savedAt: olderSave))
        #expect(loadedWeather.canDisplay(at: olderSave, deadline: deadline, savedAt: olderSave))
        #expect(deadlineModel.backgroundBundle(at: olderSave.addingTimeInterval(-1)) == nil)
        #expect(loadedWeather.canDisplay(at: deadline.addingTimeInterval(-1), deadline: deadline))
        #expect(!loadedWeather.canDisplay(at: deadline, deadline: deadline))
        #expect(deadlineModel.backgroundBundle(at: deadline.addingTimeInterval(-1))?.temperature == 12)
        #expect(deadlineModel.backgroundBundle(at: deadline) == nil)
        #expect(store.data(forKey: WeatherSnapshotCache.storageKey) == earlierBytes)
        let expiredCache = WeatherCache(fileURL: folder.appendingPathComponent("expired-display.json"))
        let expiredWeather = savedBundle(date: now.addingTimeInterval(-WeatherSnapshotCache.maximumAge - 1))
        let expiredModel = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: expiredCache, cached: expiredWeather)
        #expect(expiredModel.currentBundle == nil)
        #expect(expiredModel.bundles[place.id]?.temperature == 12)
        #expect(expiredModel.pages == [place])
        let futureWeather = savedBundle(date: now.addingTimeInterval(3600))
        let futureCache = WeatherCache(fileURL: folder.appendingPathComponent("future-current.json"))
        let futureModel = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: futureCache, initialFresh: futureWeather)
        #expect(futureModel.currentBundle == nil)
        #expect(futureModel.bundles[place.id]?.temperature == 12)
        #expect(futureModel.backgroundBundle(at: now.addingTimeInterval(3600))?.temperature == 12)
        SyntheticWeatherProtocol.setFuture(false)
        await deadlineModel.ensureLoaded(place.id, force: true)
        #expect(deadlineModel.cachedWeatherDeadlines[place.id] == nil)
        #expect(deadlineModel.cachedWeatherSavedAt[place.id] == nil)
        #expect(deadlineModel.backgroundBundle(at: Date())?.temperature == 20)

        SyntheticWeatherProtocol.setFuture(true)
        for (storedPlace, timestamp) in [(other, now.addingTimeInterval(-60)), (place, now.addingTimeInterval(-WeatherSnapshotCache.maximumAge - 1))] {
            // Simulate an older persisted record directly: current saves reject stale data.
            let record = WeatherSnapshotCache.Snapshot(place: storedPlace, weather: savedBundle(date: timestamp), savedAt: now)
            store.set(try JSONEncoder().encode(record), forKey: WeatherSnapshotCache.storageKey)
            let isolatedCache = WeatherCache(fileURL: folder.appendingPathComponent("\(UUID().uuidString).json"))
            let invalidModel = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: isolatedCache, snapshotLoader: loader)
            await invalidModel.ensureLoaded(place.id, force: true)
            #expect(invalidModel.bundles[place.id] == nil)
            #expect(invalidModel.errors[place.id] != nil)
            #expect(invalidModel.pages == [place])
        }
    }

    @Test("本体モデルは通信断でも保存済み天気を示し、通信回復後に更新する")
    @MainActor func viewModelRecoversAfterOfflineFailure() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-offline-qa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let place = SavedPlace(name: "Synthetic City", detail: "", latitude: 35.68, longitude: 139.76)
        let cache = WeatherCache(fileURL: folder.appendingPathComponent("weather-cache.json"))
        let model = WeatherViewModel(qaPlace: place, service: WeatherService(session: session), cache: cache, cached: savedBundle())
        SyntheticWeatherProtocol.reset()
        SyntheticWeatherProtocol.setOffline(true)
        await model.ensureLoaded(place.id, force: true)
        #expect(model.bundles[place.id]?.temperature == 12)
        #expect(model.cachedBundleIDs.contains(place.id))
        #expect(model.errors[place.id] == URLError(.notConnectedToInternet).soradamaMessage)
        #expect(model.loadingIDs.isEmpty)
        #expect(model.pages == [place])
        SyntheticWeatherProtocol.setOffline(false)
        await model.ensureLoaded(place.id, force: true)
        await model.qaWaitForWeatherCacheSave()
        #expect(model.bundles[place.id]?.temperature == 20)
        #expect(!model.cachedBundleIDs.contains(place.id))
        #expect(model.errors[place.id] == nil)
        #expect(model.loadingIDs.isEmpty)
        #expect(model.pages == [place])
        #expect(await cache.load()[place.id]?.temperature == 20)
        #expect(SyntheticWeatherProtocol.requestCount() == 2)
    }

    @Test("地点切替時は前の地点の天気を表示せず、それぞれの取得結果を保持する")
    @MainActor func switchingPlacesKeepsWeatherSeparate() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-places-qa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let first = SavedPlace(name: "Place A", detail: "", latitude: 35, longitude: 139)
        let second = SavedPlace(name: "Place B", detail: "", latitude: 43, longitude: 141)
        let cache = WeatherCache(fileURL: folder.appendingPathComponent("weather-cache.json"))
        let model = WeatherViewModel(qaPlace: first, service: WeatherService(session: session), cache: cache,
                                     cached: savedBundle(), additionalPlaces: [second])
        SyntheticWeatherProtocol.reset()

        #expect(model.backgroundBundle?.temperature == 12)
        model.selectionID = second.id
        #expect(model.backgroundBundle?.temperature == nil)
        await model.ensureLoaded(second.id, force: true)
        await model.qaWaitForWeatherCacheSave()
        #expect(model.backgroundBundle?.temperature == 20)
        #expect(model.bundles[first.id]?.temperature == 12)
        #expect(model.bundles[second.id]?.temperature == 20)
        model.selectionID = first.id
        #expect(model.backgroundBundle?.temperature == 12)
        let saved = await cache.load()
        #expect(saved[first.id]?.temperature == 12)
        #expect(saved[second.id]?.temperature == 20)
        #expect(model.pages == [first, second])
    }

    @Test("別地点の不正な時差と通信断は選択地点に以前の天気を流用しない")
    @MainActor func failedOtherPlaceDoesNotBorrowPreviousWeather() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-place-failure-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let first = SavedPlace(name: "Place A", detail: "", latitude: 35, longitude: 139)
        let second = SavedPlace(name: "Place B", detail: "", latitude: 43, longitude: 141)
        let model = WeatherViewModel(qaPlace: first, service: WeatherService(session: session),
                                     cache: WeatherCache(fileURL: folder.appendingPathComponent("weather.json")),
                                     cached: savedBundle(), additionalPlaces: [second])
        SyntheticWeatherProtocol.reset()
        model.selectionID = second.id
        for invalidZone in [true, false] {
            SyntheticWeatherProtocol.setInvalidTimeZone(invalidZone)
            SyntheticWeatherProtocol.setOffline(!invalidZone)
            await model.ensureLoaded(second.id, force: true)
            #expect(model.backgroundBundle == nil)
            #expect(model.bundles[second.id] == nil && model.errors[second.id] != nil)
            #expect(model.bundles[first.id]?.temperature == 12)
            #expect(model.pages == [first, second])
        }
        SyntheticWeatherProtocol.setOffline(false)
        await model.ensureLoaded(second.id, force: true)
        #expect(model.backgroundBundle?.temperature == 20 && model.errors[second.id] == nil)
        #expect(model.bundles[first.id]?.temperature == 12)
    }

    @Test("地点切替後に前の地点の応答が届いても表示中の天気を上書きしない")
    @MainActor func delayedResponseDoesNotOverwriteSelectedPlace() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-delayed-place-qa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { SyntheticWeatherProtocol.releasePendingResponse(); session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let first = SavedPlace(name: "Place A", detail: "", latitude: 0, longitude: 0)
        let second = SavedPlace(name: "Place B", detail: "", latitude: 48, longitude: 2)
        let cache = WeatherCache(fileURL: folder.appendingPathComponent("weather-cache.json"))
        let model = WeatherViewModel(qaPlace: first, service: WeatherService(session: session), cache: cache,
                                     additionalPlaces: [second])
        SyntheticWeatherProtocol.reset()
        SyntheticWeatherProtocol.holdZeroLatitudeResponse()
        let firstRequest = Task { await model.ensureLoaded(first.id, force: true) }
        for _ in 0..<200 {
            if SyntheticWeatherProtocol.hasPendingResponse() { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(SyntheticWeatherProtocol.hasPendingResponse())
        model.selectionID = second.id
        await model.ensureLoaded(second.id, force: true)
        #expect(model.backgroundBundle?.temperature == 20)
        #expect(model.bundles[first.id]?.temperature == nil)

        SyntheticWeatherProtocol.releasePendingResponse()
        await firstRequest.value
        await model.qaWaitForWeatherCacheSave()
        #expect(model.selectionID == second.id)
        #expect(model.backgroundBundle?.temperature == 20)
        #expect(model.bundles[first.id]?.temperature == 10)
        #expect(model.bundles[second.id]?.temperature == 20)
        let saved = await cache.load()
        #expect(saved[first.id]?.temperature == 10)
        #expect(saved[second.id]?.temperature == 20)
    }

    @Test("現在地の移動後は遅れて届いた移動前の成功・失敗を破棄する", arguments: [false, true])
    @MainActor func movingCurrentLocationRejectsOldResponse(oldRequestFails: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-moving-place-qa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { SyntheticWeatherProtocol.releasePendingResponse(); session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let oldPlace = SavedPlace(name: "Old location", detail: "", latitude: 0, longitude: 0, isCurrentLocation: true)
        let newPlace = SavedPlace(name: "New location", detail: "", latitude: 48, longitude: 2, isCurrentLocation: true)
        let cache = WeatherCache(fileURL: folder.appendingPathComponent("weather-cache.json"))
        let model = WeatherViewModel(qaPlace: oldPlace, service: WeatherService(session: session), cache: cache, cached: savedBundle())
        SyntheticWeatherProtocol.reset()
        SyntheticWeatherProtocol.holdZeroLatitudeResponse()
        let oldRequest = Task { await model.ensureLoaded(oldPlace.id, force: true) }
        for _ in 0..<200 {
            if SyntheticWeatherProtocol.hasPendingResponse() { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(SyntheticWeatherProtocol.hasPendingResponse())
        model.qaSetPrimaryPlace(newPlace)
        #expect(model.pages == [newPlace])
        #expect(model.backgroundBundle?.temperature == nil)
        await model.ensureLoaded(newPlace.id, force: true)
        #expect(model.backgroundBundle?.temperature == 20)

        if oldRequestFails {
            SyntheticWeatherProtocol.failPendingResponse()
        } else {
            SyntheticWeatherProtocol.releasePendingResponse()
        }
        await oldRequest.value
        await model.qaWaitForWeatherCacheSave()
        #expect(model.pages == [newPlace])
        #expect(model.backgroundBundle?.temperature == 20)
        #expect(model.bundles[newPlace.id]?.temperature == 20)
        #expect(model.errors[newPlace.id] == nil)
        #expect(model.loadingIDs.isEmpty)
        #expect(await cache.load()[newPlace.id]?.temperature == nil)
    }

    @Test("近くの現在地へ更新すると天気を保ち、古い応答は採用しない")
    @MainActor func nearbyCurrentLocationKeepsWeatherAndRejectsOldResponse() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-nearby-place-qa-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { SyntheticWeatherProtocol.releasePendingResponse(); session.invalidateAndCancel(); SyntheticWeatherProtocol.reset() }
        let original = SavedPlace(name: "Location A", detail: "", latitude: 0, longitude: 0, isCurrentLocation: true)
        let nearby = SavedPlace(name: "Location B", detail: "", latitude: 0.001, longitude: 0, isCurrentLocation: true)
        #expect(WeatherSnapshotCache.locationsAreNearby(original, nearby))
        let cache = WeatherCache(fileURL: folder.appendingPathComponent("weather-cache.json"))
        let model = WeatherViewModel(qaPlace: original, service: WeatherService(session: session), cache: cache, cached: savedBundle())
        SyntheticWeatherProtocol.reset()
        SyntheticWeatherProtocol.holdZeroLatitudeResponse()
        let oldRequest = Task { await model.ensureLoaded(original.id, force: true) }
        for _ in 0..<200 {
            if SyntheticWeatherProtocol.hasPendingResponse() { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(SyntheticWeatherProtocol.hasPendingResponse())
        model.qaSetPrimaryPlace(nearby)
        #expect(model.pages == [nearby])
        #expect(model.backgroundBundle?.temperature == 12)
        await model.ensureLoaded(nearby.id, force: true)
        #expect(model.backgroundBundle?.temperature == 20)
        SyntheticWeatherProtocol.releasePendingResponse()
        await oldRequest.value
        await model.qaWaitForWeatherCacheSave()
        #expect(model.backgroundBundle?.temperature == 20)
        #expect(model.pages == [nearby])
        #expect(model.loadingIDs.isEmpty)
    }

    @Test("閲覧だけでは通知を動かさず、ホーム変更で直近の予報に入れ替え、圏外なら旧地点を解除する")
    @MainActor func alertUpdatesFollowHomeNotBrowsing() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        SyntheticWeatherProtocol.reset()
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset(); try? FileManager.default.removeItem(at: file) }
        let a = SavedPlace(name: "A", detail: "", latitude: 0, longitude: 0)
        let b = SavedPlace(name: "B", detail: "", latitude: 1, longitude: 1)
        let c = SavedPlace(name: "C", detail: "", latitude: 2, longitude: 2)
        var changes: [String] = []
        let model = WeatherViewModel(qaPlace: a, service: WeatherService(session: session),
                                     cache: WeatherCache(fileURL: file), cached: savedBundle(date: .now),
                                     additionalPlaces: [b, c], updateHomeAlerts: { bundle, name in
            changes.append(bundle == nil ? "cancel" : name)
        })
        model.selectionID = b.id
        await model.ensureLoaded(b.id)
        await model.qaWaitForWeatherCacheSave()
        #expect(changes.isEmpty)
        model.qaSetPrimaryPlace(b)
        await model.ensureLoaded(b.id)
        model.qaSetPrimaryPlace(b)
        #expect(SyntheticWeatherProtocol.requestCount() == 1)
        #expect(changes == ["B"])
        SyntheticWeatherProtocol.setOffline(true)
        model.qaSetPrimaryPlace(c)
        #expect(changes == ["B", "cancel"])
        await model.ensureLoaded(c.id)
        #expect(changes == ["B", "cancel"])
        SyntheticWeatherProtocol.setOffline(false)
        await model.ensureLoaded(c.id, force: true)
        await model.qaWaitForWeatherCacheSave()
        #expect(changes == ["B", "cancel", "C"])
        model.qaSetPrimaryPlace(a)
        #expect(model.cachedBundleIDs.contains(a.id))
        #expect(changes == ["B", "cancel", "C", "cancel"])
    }

    @Test("固定都市を経由して現在地に戻るとき、前の街の予報を移動先に出さない")
    @MainActor func returnToCurrentLocationAfterFixedCity() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        SyntheticWeatherProtocol.reset()
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset(); try? FileManager.default.removeItem(at: file) }
        let old = SavedPlace(name: "A", detail: "", latitude: 0, longitude: 0, isCurrentLocation: true)
        let city = SavedPlace(name: "C", detail: "", latitude: 1, longitude: 1)
        let destination = SavedPlace(name: "B", detail: "", latitude: 2, longitude: 2, isCurrentLocation: true)
        let saved = WeatherSnapshotCache.Snapshot(place: old, weather: savedBundle(), savedAt: .now)
        let model = WeatherViewModel(qaPlace: old, service: WeatherService(session: session),
                                     cache: WeatherCache(fileURL: file), snapshotLoader: { place in
            WeatherSnapshotCache.isValid(saved, for: place, now: .now) ? saved : nil
        }, initialFresh: savedBundle(date: .now), additionalPlaces: [city])
        model.selectionID = city.id
        await model.ensureLoaded(city.id)
        await model.qaWaitForWeatherCacheSave()
        #expect(model.bundles[old.id]?.temperature == 12)
        model.qaSetPrimaryPlace(city)
        #expect(model.currentBundle?.temperature == 20)
        SyntheticWeatherProtocol.setOffline(true)
        model.qaSetPrimaryPlace(destination)
        #expect(model.currentBundle == nil)
        await model.ensureLoaded(destination.id, force: true)
        #expect(model.pages == [destination, city])
        #expect(model.errors[destination.id] != nil)
        #expect(model.currentBundle == nil && !model.cachedBundleIDs.contains(destination.id))
        #expect(model.bundles[city.id]?.temperature == 20)
        model.qaSetPrimaryPlace(old)
        await model.ensureLoaded(old.id, force: true)
        #expect(model.currentBundle?.temperature == 12 && model.cachedBundleIDs.contains(old.id))
        model.qaSetPrimaryPlace(city)
        #expect(model.cachedWeatherDeadlines[old.id] == nil && model.cachedWeatherSavedAt[old.id] == nil)
        #expect(model.errors[old.id] == nil)
    }

    @Test("開き続けた画面でも、通信で得た予報は対象時刻から6時間で表示を終える")
    @MainActor func freshWeatherExpiresOnScreen() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let weather = savedBundle()
        let model = WeatherViewModel(qaPlace: .fallback, service: WeatherService(),
                                     cache: WeatherCache(fileURL: file), initialFresh: weather)
        let end = weather.fetchedAt.addingTimeInterval(6 * 3600)
        #expect(model.backgroundBundle(at: end.addingTimeInterval(-1))?.temperature == 12)
        #expect(model.backgroundBundle(at: end) == nil)
        #expect(model.backgroundBundle(at: end.addingTimeInterval(1)) == nil)
    }

    @Test("手動更新は15分以内でも毎回測位し、失敗時は前回地点と明示。固定都市・別ページでは測位しない")
    @MainActor func pullRechecksOnlyVisibleCurrentLocation() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        SyntheticWeatherProtocol.reset()
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset(); try? FileManager.default.removeItem(at: file) }
        let home = SavedPlace(name: "A", detail: "", latitude: 0, longitude: 0, isCurrentLocation: true)
        let moved = SavedPlace(name: "B", detail: "", latitude: 2, longitude: 2, isCurrentLocation: true)
        let city = SavedPlace(name: "C", detail: "", latitude: 1, longitude: 1)
        let model = WeatherViewModel(qaPlace: home, service: WeatherService(session: session),
                                     cache: WeatherCache(fileURL: file), initialFresh: savedBundle(date: .now),
                                     additionalPlaces: [city])
        var count = 0
        model.qaResolveLocation = {
            count += 1
            if count == 2 { throw LocationError.unavailable }
            return moved
        }
        await model.pullToRefresh(home.id)
        #expect(model.pages.first == moved)
        #expect(model.currentBundle?.temperature == 20)
        await model.refreshAfterBackground()
        #expect(count == 1)
        #expect(SyntheticWeatherProtocol.requestCount() == 1)
        await model.pullToRefresh(home.id)
        #expect(model.showsLastKnownLocation)
        #expect(model.pages.first == moved)
        await model.pullToRefresh(home.id)
        #expect(!model.showsLastKnownLocation)
        #expect(count == 3)
        #expect(SyntheticWeatherProtocol.requestCount() == 3)
        #expect(SyntheticWeatherProtocol.pastDayCount() == 3)
        model.selectionID = city.id
        await model.pullToRefresh(home.id)
        await model.pullToRefresh(city.id)
        #expect(count == 3)
        #expect(SyntheticWeatherProtocol.requestCount() == 4)
        model.selectionID = home.id
        model.qaResolveLocation = { [weak model] in
            model?.qaSetPrimaryPlace(city)
            return home
        }
        await model.pullToRefresh(home.id)
        #expect(model.pages.first == city)
        #expect(model.primaryLocationMode == .selectedCity)
        #expect(SyntheticWeatherProtocol.requestCount() == 4)
        model.qaResolveLocation = { Issue.record("Fixed city requested location"); return home }
        await model.pullToRefresh(city.id)
        #expect(SyntheticWeatherProtocol.requestCount() == 5)
        await model.qaWaitForWeatherCacheSave()
    }

    @Test("復帰時は15分に1回だけ現在地を確認し、移動先と登録都市を保持する")
    @MainActor func foregroundLocationRefresh() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset(); try? FileManager.default.removeItem(at: file) }
        let old = SavedPlace(name: "Old", detail: "", latitude: 0, longitude: 0, isCurrentLocation: true)
        let new = SavedPlace(name: "New", detail: "", latitude: 2, longitude: 2, isCurrentLocation: true)
        let city = SavedPlace(name: "Saved", detail: "", latitude: 1, longitude: 1)
        let cache = WeatherCache(fileURL: file)
        let model = WeatherViewModel(qaPlace: old, service: WeatherService(session: session), cache: cache,
                                     initialFresh: savedBundle(date: .now), additionalPlaces: [city])
        var checks = 0
        model.qaResolveLocation = {
            checks += 1
            if checks == 1 { throw LocationError.unavailable }
            return new
        }
        let start = ContinuousClock.now
        await model.refreshAfterBackground(now: start)
        #expect(model.pages == [old, city])
        #expect(model.showsLastKnownLocation)
        await model.refreshAfterBackground(now: start.advanced(by: .seconds(899)))
        #expect(checks == 1)
        await model.refreshAfterBackground(now: start.advanced(by: .seconds(900)))
        #expect(checks == 2)
        #expect(model.pages == [new, city])
        #expect(!model.showsLastKnownLocation)
        #expect(model.backgroundBundle?.temperature == 20)
        model.selectionID = city.id
        await model.refreshAfterBackground(now: start.advanced(by: .seconds(3600)))
        #expect(checks == 2)
        #expect(model.selectionID == city.id)
        await model.qaWaitForWeatherCacheSave()
        // Returning to the background during a fix still counts as a location attempt.
        model.selectionID = new.id
        model.qaResolveLocation = {
            checks += 1
            withUnsafeCurrentTask { $0?.cancel() }
            throw CancellationError()
        }
        await Task { await model.refreshAfterBackground(now: start.advanced(by: .seconds(3600))) }.value
        #expect(checks == 3)
        #expect(model.showsLastKnownLocation)
        model.qaResolveLocation = { checks += 1; return new }
        await model.refreshAfterBackground(now: start.advanced(by: .seconds(3601)))
        #expect(checks == 3)
        let fixed = WeatherViewModel(qaPlace: city, service: WeatherService(session: session), cache: cache,
                                     initialFresh: savedBundle(date: .now))
        fixed.qaResolveLocation = { Issue.record("Fixed cities must not request location"); return new }
        await fixed.refreshAfterBackground()
        #expect(fixed.pages == [city])
    }

    @Test("移動先が近くても別の街なら直前に取得した旧地点の予報で更新を止めない")
    @MainActor func foregroundMoveToNearbyTownRefreshesForecast() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset(); try? FileManager.default.removeItem(at: file) }
        let start = SavedPlace(name: "Town A", detail: "", latitude: 0, longitude: 0, isCurrentLocation: true)
        let destination = SavedPlace(name: "Town B", detail: "", latitude: 0.04, longitude: 0, isCurrentLocation: true)
        let model = WeatherViewModel(qaPlace: start, service: WeatherService(session: session), cache: WeatherCache(fileURL: file),
                                     initialFresh: savedBundle(date: .now))
        model.qaResolveLocation = { destination }
        await model.refreshAfterBackground()
        #expect(model.pages.first == destination)
        #expect(model.movedAt != nil && model.movedAt == model.locationCheckedAt)
        #expect(model.currentBundle?.temperature == 20)
        await model.qaWaitForWeatherCacheSave()
    }

    @Test("通知の時間変更と、通知時刻を過ぎた自然な繰り上がりを区別する")
    @MainActor func rainPlanUsesTheScheduledInterval() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let plan = RainAlertPlan()
        func weather(_ offset: Double) -> WeatherBundle {
            savedBundle(date: now, hours: [HourForecast(id: 0, date: now.addingTimeInterval(offset + 3600),
                                                       temperature: 19, kind: .clear, isDay: true,
                                                       precipitationProbability: 65)])
        }
        plan.update(weather(3600), placeName: "A", now: now)
        let first = try #require(plan.window)
        #expect(first.start == now.addingTimeInterval(3600))
        #expect(first.end == now.addingTimeInterval(7200))
        #expect(first.probability == 65 && first.changedAt == nil)
        plan.update(weather(7200), placeName: "A", now: now)
        #expect(plan.window?.changedAt == now)
        plan.update(weather(10800), placeName: "A", now: now.addingTimeInterval(5400))
        #expect(plan.window?.changedAt == nil)
        plan.update(savedBundle(date: now), placeName: "A", now: now)
        #expect(plan.window == nil)
    }

    @Test("前回地点の雨通知を一時停止し、同じ街の再確認では取得済み予報で再開する")
    @MainActor func failedLocationBlocksBackgroundRainAndRecovers() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SyntheticWeatherProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel(); SyntheticWeatherProtocol.reset(); try? FileManager.default.removeItem(at: file) }
        SyntheticWeatherProtocol.reset()
        let home = SavedPlace(name: "Home", detail: "", latitude: 0, longitude: 0, isCurrentLocation: true)
        let city = SavedPlace(name: "Away", detail: "", latitude: 2, longitude: 2)
        let now = Date()
        let weather = savedBundle(date: now, hours: [HourForecast(id: 0, date: now.addingTimeInterval(7200),
                                                               temperature: 19, kind: .clear, isDay: true,
                                                               precipitationProbability: 65)])
        var morningUpdates: [String] = []
        let model = WeatherViewModel(qaPlace: home, service: WeatherService(session: session),
                                     cache: WeatherCache(fileURL: file), initialFresh: weather, additionalPlaces: [city],
                                     updateHomeAlerts: { bundle, name in
            morningUpdates.append(bundle == nil ? "cancel" : name)
        })
        model.qaEnableRainAlerts()
        let inFlight = model.rainPlan.morningRevision
        #expect(model.rainWindow(for: home.id, now: now)?.probability == 65)
        #expect(model.rainWindow(for: city.id, now: now) == nil)
        let start = ContinuousClock.now
        model.qaResolveLocation = { [weak model] in
            #expect(model?.refreshingLocation == true)
            throw LocationError.unavailable
        }
        await model.refreshAfterBackground(now: start)
        #expect(model.rainAlertsEnabled && model.rainPlan.paused)
        #expect(model.locationCheckedAt == nil && !model.refreshingLocation)
        model.rainPlan.update(weather, placeName: home.name)
        #expect(model.rainPlan.window == nil)
        #expect(!model.rainPlan.canRefreshMorning(since: inFlight))
        #expect(!model.rainPlan.canRefreshMorning(since: model.rainPlan.morningRevision))
        #expect(morningUpdates.isEmpty)
        model.qaResolveLocation = { home }
        await model.refreshAfterBackground(now: start.advanced(by: .seconds(900)))
        #expect(model.locationCheckedAt != nil && model.movedAt == nil)
        #expect(!model.rainPlan.paused && model.rainWindow(for: home.id, now: now)?.probability == 65)
        #expect(model.rainWindow(for: home.id, now: now.addingTimeInterval(7200)) == nil)
        #expect(SyntheticWeatherProtocol.requestCount() == 0)
        #expect(morningUpdates == ["Home"])
        #expect(!model.rainPlan.canRefreshMorning(since: inFlight))
        #expect(model.rainPlan.canRefreshMorning(since: model.rainPlan.morningRevision))
        model.qaSetPrimaryPlace(city)
        #expect(morningUpdates == ["Home", "cancel"])
        #expect(model.rainPlan.window == nil && model.locationCheckedAt == nil)
    }

    private func savedBundle(date: Date = Date().addingTimeInterval(-1800), hours: [HourForecast] = []) -> WeatherBundle {
        return WeatherBundle(fetchedAt: date, timeZoneID: "UTC", temperature: 12,
                             apparentTemperature: 11, kind: .cloudy, isDay: true,
                             humidity: 50, windSpeed: 3, windDirection: 180, pressure: 1013,
                             uvIndex: nil, visibility: nil, sunrise: date,
                             sunset: date.addingTimeInterval(43_200), hours: hours, days: [])
    }
}
