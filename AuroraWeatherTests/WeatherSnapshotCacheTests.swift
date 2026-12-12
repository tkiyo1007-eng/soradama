import Foundation
import Testing
@testable import AuroraWeather

struct WeatherSnapshotCacheTests {
    @Test("保存天気のWidget予定は期限切れ表示を用意し、期限後に古い値を含めない")
    func widgetTimelineExpiry() {
        struct Entry: Equatable { let date: Date; let hasWeather: Bool }
        let now = Date(timeIntervalSince1970: 2_000_000)
        let current = Entry(date: now, hasWeather: true)
        let expired: (Date) -> Entry = { Entry(date: $0, hasWeather: false) }
        let deadline = now.addingTimeInterval(120)
        #expect(WeatherSnapshotCache.timelineEntries(current: current, at: now, expires: nil, expired: expired) == [current])
        #expect(WeatherSnapshotCache.timelineEntries(current: current, at: now, expires: deadline, expired: expired) == [current, expired(deadline)])
        #expect(WeatherSnapshotCache.timelineEntries(current: current, at: now, expires: now, expired: expired) == [expired(now)])
        #expect(WeatherSnapshotCache.timelineEntries(current: current, at: now, expires: now.addingTimeInterval(-1), expired: expired) == [expired(now)])
        let fresh = bundle(temperature: 18, date: now.addingTimeInterval(-90))
        let targetLimit = now.addingTimeInterval(6 * 3600 - 90)
        #expect(WeatherSnapshotCache.timelineEntries(current: current, at: now, expires: fresh.displayDeadline, expired: expired)
                == [current, expired(targetLimit)])
        #expect(!fresh.canDisplay(at: targetLimit))
    }
    @Test("共有天気の表示期限は保存時刻と対象時刻の早い方から6時間")
    func displayDeadlineUsesEarlierTimestamp() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let tokyo = place(name: "Tokyo", latitude: 35.6895, longitude: 139.6917)
        let olderWeather = WeatherSnapshotCache.Snapshot(place: tokyo, weather: bundle(temperature: 18, date: now.addingTimeInterval(-120)), savedAt: now)
        let olderSave = WeatherSnapshotCache.Snapshot(place: tokyo, weather: bundle(temperature: 18, date: now.addingTimeInterval(120)), savedAt: now)
        #expect(olderWeather.displayDeadline == now.addingTimeInterval(WeatherSnapshotCache.maximumAge - 120))
        #expect(olderSave.displayDeadline == now.addingTimeInterval(WeatherSnapshotCache.maximumAge))
    }
    @Test("保存時刻だけでなく天気の対象時刻も6時間以内の共有キャッシュを使う")
    func rejectsOldWeatherEvenWhenRecentlySaved() throws {
        let stale = try makeStore()
        let valid = try makeStore()
        defer { clear(stale); clear(valid) }
        let now = Date(timeIntervalSince1970: 2_000_000)
        let place = place(name: "Tokyo", latitude: 35.6895, longitude: 139.6917)
        let limit = WeatherSnapshotCache.maximumAge
        WeatherSnapshotCache.save(bundle(temperature: 18, date: now.addingTimeInterval(-limit)), place: place, now: now.addingTimeInterval(-60), to: [valid.defaults])
        try insertSnapshot(bundle(temperature: 30, date: now.addingTimeInterval(-limit - 1)), place: place, savedAt: now, into: stale.defaults)
        #expect(WeatherSnapshotCache.load(place: place, now: now, from: [stale.defaults]) == nil)
        #expect(WeatherSnapshotCache.load(place: place, now: now, from: [stale.defaults, valid.defaults])?.weather.temperature == 18)
        #expect(WeatherSnapshotCache.load(place: place, now: now.addingTimeInterval(1), from: [valid.defaults]) == nil)
    }
    @Test("未来に大きくずれた共有天気は無視し、有効な保存値を使う")
    func ignoresFutureWeatherAndKeepsValidSnapshot() throws {
        let invalid = try makeStore()
        let valid = try makeStore()
        defer { clear(invalid); clear(valid) }
        let now = Date(timeIntervalSince1970: 2_000_000)
        let tokyo = place(name: "Tokyo", latitude: 35.6895, longitude: 139.6917)
        WeatherSnapshotCache.save(bundle(temperature: 20, date: now.addingTimeInterval(-900)), place: tokyo, now: now.addingTimeInterval(-60), to: [valid.defaults])
        try insertSnapshot(bundle(temperature: 30, date: now.addingTimeInterval(1801)), place: tokyo, savedAt: now, into: invalid.defaults)
        #expect(WeatherSnapshotCache.load(place: tokyo, now: now, from: [invalid.defaults, valid.defaults])?.weather.temperature == 20)
        WeatherSnapshotCache.save(bundle(temperature: 25, date: now.addingTimeInterval(1800)), place: tokyo, now: now, to: [invalid.defaults])
        #expect(WeatherSnapshotCache.load(place: tokyo, now: now, from: [invalid.defaults])?.weather.temperature == 25)
    }
    @Test("無効な新しい天気は有効な共有キャッシュを上書きしない")
    func invalidSavePreservesUsableSnapshot() throws {
        let store = try makeStore()
        defer { clear(store) }
        let now = Date(timeIntervalSince1970: 2_000_000)
        let location = place(name: "Tokyo", latitude: 35.6895, longitude: 139.6917)
        WeatherSnapshotCache.save(bundle(temperature: 20, date: now.addingTimeInterval(-60)), place: location, now: now, to: [store.defaults])
        let original = try #require(store.defaults.data(forKey: WeatherSnapshotCache.storageKey))
        for date in [now.addingTimeInterval(1801), now.addingTimeInterval(-WeatherSnapshotCache.maximumAge - 1)] {
            WeatherSnapshotCache.save(bundle(temperature: 30, date: date), place: location, now: now, to: [store.defaults])
            #expect(store.defaults.data(forKey: WeatherSnapshotCache.storageKey) == original)
            #expect(WeatherSnapshotCache.load(place: location, now: now, from: [store.defaults])?.weather.temperature == 20)
        }
    }

    @Test("都市と現在地の共有キャッシュは古い天気による上書きを防ぐ", arguments: [false, true])
    func staleSavePreservesCityAndCurrentLocation(_ current: Bool) throws {
        let first = try makeStore(), second = try makeStore()
        defer { clear(first); clear(second) }
        let stores = [first.defaults, second.defaults]
        let now = Date(timeIntervalSince1970: 2_000_000)
        let location = place(name: "Synthetic", latitude: 35.68, longitude: 139.76, isCurrentLocation: current)
        WeatherSnapshotCache.save(bundle(temperature: 20, date: now.addingTimeInterval(-60)), place: location, now: now, to: stores)
        let before = try stores.map { try #require($0.data(forKey: WeatherSnapshotCache.storageKey)) }
        WeatherSnapshotCache.save(bundle(temperature: 30, date: now.addingTimeInterval(-7 * 3600)), place: location, now: now, to: stores)
        #expect(stores.map { $0.data(forKey: WeatherSnapshotCache.storageKey) } == before.map(Optional.some))
        #expect(WeatherSnapshotCache.load(place: location, now: now, from: stores)?.weather.temperature == 20)
    }

    @Test("不正なタイムゾーンの共有キャッシュは無視し、別の有効な保存値を使う")
    func rejectsInvalidTimeZoneAndPreservesValidStore() throws {
        let invalid = try makeStore()
        let valid = try makeStore()
        defer { clear(invalid); clear(valid) }
        let now = Date(timeIntervalSince1970: 2_000_000)
        let location = place(name: "Tokyo", latitude: 35.6895, longitude: 139.6917)
        let normal = bundle(temperature: 20, date: now)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(normal)) as? [String: Any])
        object["timeZoneID"] = "Invalid/Zone"
        let broken = try JSONDecoder().decode(WeatherBundle.self, from: JSONSerialization.data(withJSONObject: object))
        WeatherSnapshotCache.save(normal, place: location, now: now, to: [valid.defaults])
        let bytes = try #require(valid.defaults.data(forKey: WeatherSnapshotCache.storageKey))
        WeatherSnapshotCache.save(broken, place: location, now: now, to: [valid.defaults])
        #expect(valid.defaults.data(forKey: WeatherSnapshotCache.storageKey) == bytes)
        try insertSnapshot(broken, place: location, savedAt: now, into: invalid.defaults)
        #expect(WeatherSnapshotCache.load(place: location, now: now, from: [invalid.defaults]) == nil)
        #expect(WeatherSnapshotCache.load(place: location, now: now, from: [invalid.defaults, valid.defaults])?.weather.temperature == 20)
    }

    private func insertSnapshot(_ weather: WeatherBundle, place: SavedPlace, savedAt: Date, into defaults: UserDefaults) throws {
        let snapshot = WeatherSnapshotCache.Snapshot(place: place, weather: weather, savedAt: savedAt)
        defaults.set(try JSONEncoder().encode(snapshot), forKey: WeatherSnapshotCache.storageKey)
    }
    @Test("天気キャッシュは全ストアに保存し最新の有効値を返す")
    func savesEveryStoreAndLoadsNewestValidSnapshot() throws {
        let first = try makeStore()
        let second = try makeStore()
        defer {
            clear(first)
            clear(second)
        }

        let now = Date(timeIntervalSince1970: 2_000_000)
        let tokyo = place(name: "Tokyo", latitude: 35.6895, longitude: 139.6917)
        WeatherSnapshotCache.save(
            bundle(temperature: 18),
            place: tokyo,
            now: now.addingTimeInterval(-60),
            to: [first.defaults, second.defaults]
        )

        #expect(first.defaults.data(forKey: WeatherSnapshotCache.storageKey) != nil)
        #expect(second.defaults.data(forKey: WeatherSnapshotCache.storageKey) != nil)

        WeatherSnapshotCache.save(
            bundle(temperature: 24),
            place: tokyo,
            now: now,
            to: [second.defaults]
        )

        let loaded = WeatherSnapshotCache.load(
            place: tokyo,
            now: now,
            from: [first.defaults, second.defaults]
        )
        #expect(loaded?.weather.temperature == 24)
        #expect(loaded?.savedAt == now)
    }

    @Test("同じ地点の6時間以内だけ復元する")
    func acceptsOnlyMatchingPlaceWithinSixHours() throws {
        let store = try makeStore()
        defer { clear(store) }

        let savedAt = Date(timeIntervalSince1970: 2_000_000)
        let tokyo = place(name: "Tokyo", latitude: 35.6895, longitude: 139.6917)
        let sydney = place(name: "Sydney", latitude: -33.8688, longitude: 151.2093)
        WeatherSnapshotCache.save(
            bundle(temperature: 20),
            place: tokyo,
            now: savedAt,
            to: [store.defaults]
        )

        #expect(
            WeatherSnapshotCache.load(
                place: tokyo,
                now: savedAt.addingTimeInterval(WeatherSnapshotCache.maximumAge),
                from: [store.defaults]
            ) != nil
        )
        #expect(
            WeatherSnapshotCache.load(
                place: tokyo,
                now: savedAt.addingTimeInterval(WeatherSnapshotCache.maximumAge + 1),
                from: [store.defaults]
            ) == nil
        )
        #expect(
            WeatherSnapshotCache.load(
                place: sydney,
                now: savedAt.addingTimeInterval(60),
                from: [store.defaults]
            ) == nil
        )
        #expect(
            WeatherSnapshotCache.load(
                place: tokyo,
                now: savedAt.addingTimeInterval(-1),
                from: [store.defaults]
            ) == nil
        )
    }

    @Test("破損したキャッシュを無視し、他の有効なストアへフォールバックする")
    func ignoresCorruptionAndFallsBackToAnotherStore() throws {
        let corrupt = try makeStore()
        let valid = try makeStore()
        defer {
            clear(corrupt)
            clear(valid)
        }

        corrupt.defaults.set(Data("not-json".utf8), forKey: WeatherSnapshotCache.storageKey)
        let now = Date(timeIntervalSince1970: 2_000_000)
        let london = place(name: "London", latitude: 51.5074, longitude: -0.1278)
        WeatherSnapshotCache.save(
            bundle(temperature: 16),
            place: london,
            now: now,
            to: [valid.defaults]
        )

        let loaded = WeatherSnapshotCache.load(
            place: london,
            now: now,
            from: [corrupt.defaults, valid.defaults]
        )
        #expect(loaded?.weather.temperature == 16)

        valid.defaults.set(Data([0xFF]), forKey: WeatherSnapshotCache.storageKey)
        #expect(
            WeatherSnapshotCache.load(
                place: london,
                now: now,
                from: [corrupt.defaults, valid.defaults]
            ) == nil
        )
    }

    @Test("現在地は固定IDでも移動後の別都市キャッシュを使わない")
    func currentLocationAlsoMatchesCoordinates() throws {
        let store = try makeStore()
        defer { clear(store) }

        let now = Date(timeIntervalSince1970: 2_000_000)
        let tokyo = place(
            name: "Current Location",
            latitude: 35.6895,
            longitude: 139.6917,
            isCurrentLocation: true
        )
        let nearbyTokyo = place(
            name: "Current Location",
            latitude: 35.7000,
            longitude: 139.7000,
            isCurrentLocation: true
        )
        let sydney = place(
            name: "Current Location",
            latitude: -33.8688,
            longitude: 151.2093,
            isCurrentLocation: true
        )
        #expect(tokyo.id == sydney.id)

        WeatherSnapshotCache.save(
            bundle(temperature: 21),
            place: tokyo,
            now: now,
            to: [store.defaults]
        )

        #expect(
            WeatherSnapshotCache.load(
                place: nearbyTokyo,
                now: now.addingTimeInterval(60),
                from: [store.defaults]
            ) != nil
        )
        #expect(
            WeatherSnapshotCache.load(
                place: sydney,
                now: now.addingTimeInterval(60),
                from: [store.defaults]
            ) == nil
        )
    }

    private struct TestStore {
        let name: String
        let defaults: UserDefaults
    }

    private func makeStore() throws -> TestStore {
        let name = "WeatherSnapshotCacheTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return TestStore(name: name, defaults: defaults)
    }

    private func clear(_ store: TestStore) {
        store.defaults.removePersistentDomain(forName: store.name)
    }

    private func place(
        name: String,
        latitude: Double,
        longitude: Double,
        isCurrentLocation: Bool = false
    ) -> SavedPlace {
        SavedPlace(
            name: name,
            detail: "",
            latitude: latitude,
            longitude: longitude,
            isCurrentLocation: isCurrentLocation
        )
    }

    private func bundle(temperature: Double, date: Date = Date(timeIntervalSince1970: 2_000_000)) -> WeatherBundle {
        return WeatherBundle(
            fetchedAt: date,
            timeZoneID: "UTC",
            temperature: temperature,
            apparentTemperature: temperature,
            kind: .clear,
            isDay: true,
            humidity: 50,
            windSpeed: 3,
            windDirection: 180,
            pressure: 1013,
            uvIndex: 2,
            visibility: 10_000,
            sunrise: date,
            sunset: date.addingTimeInterval(43_200),
            hours: [],
            days: []
        )
    }
}
