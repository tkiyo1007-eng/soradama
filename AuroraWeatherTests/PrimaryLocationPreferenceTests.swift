import Foundation
import Testing
@testable import AuroraWeather

/// 世界のどこで使っても、利用者が選んだ「自分の空」を東京や測位結果で
/// 勝手に置き換えないための永続化・移行ポリシー。
struct PrimaryLocationPreferenceTests {
    @Test("選択都市モードでは起動時に現在地で上書きしない")
    func selectedCityDoesNotResolveCurrentLocation() {
        let paris = SavedPlace(
            name: "Paris",
            detail: "France",
            latitude: 48.8566,
            longitude: 2.3522
        )
        let preference = PrimaryLocationPreference(mode: .selectedCity, place: paris)

        #expect(!SharedStore.shouldResolveCurrentLocation(for: preference))
        #expect(!SharedStore.shouldResolveWatchLocation(hasReceivedSettings: true, place: paris))
        #expect(SharedStore.shouldResolveWatchLocation(hasReceivedSettings: false, place: paris))
    }

    @Test("現在地モードと旧版利用者は起動時に測位を試す")
    func currentAndLegacyModesResolveCurrentLocation() {
        let previousLocation = SavedPlace(
            name: "Current Location",
            detail: "United States",
            latitude: 37.7749,
            longitude: -122.4194,
            isCurrentLocation: true
        )
        let current = PrimaryLocationPreference(
            mode: .currentLocation,
            place: previousLocation
        )

        #expect(SharedStore.shouldResolveCurrentLocation(for: current))
        #expect(SharedStore.shouldResolveWatchLocation(hasReceivedSettings: true, place: previousLocation))
        #expect(SharedStore.shouldResolveCurrentLocation(for: nil))
    }

    @Test("ホーム地点は選択方法とWidget互換地点へ同時に保存される")
    func primaryLocationPersistsModeAndLegacyPlace() throws {
        let first = Self.makeDefaults()
        let shared = Self.makeDefaults()
        defer {
            Self.clear(first)
            Self.clear(shared)
        }
        let sydney = SavedPlace(
            name: "Sydney",
            detail: "Australia",
            latitude: -33.8688,
            longitude: 151.2093
        )
        let preference = PrimaryLocationPreference(mode: .selectedCity, place: sydney)

        SharedStore.savePrimaryLocation(preference, to: [first.defaults, shared.defaults])

        #expect(
            SharedStore.primaryLocationPreference(from: [first.defaults, shared.defaults])
                == preference
        )
        #expect(SharedStore.lastPlace(from: [first.defaults, shared.defaults]) == sydney)
        #expect(first.defaults.data(forKey: SharedStore.lastPlaceKey) != nil)
        #expect(shared.defaults.data(forKey: SharedStore.primaryLocationPreferenceKey) != nil)
    }

    @Test("東京を明示選択した場合も未設定扱いに戻らない")
    func explicitlySelectedTokyoPersists() {
        let store = Self.makeDefaults()
        defer { Self.clear(store) }
        let tokyo = SavedPlace(
            name: "Tokyo",
            detail: "Japan",
            latitude: 35.6895,
            longitude: 139.6917
        )

        SharedStore.savePrimaryLocation(
            PrimaryLocationPreference(mode: .selectedCity, place: tokyo),
            to: [store.defaults]
        )

        let restored = SharedStore.primaryLocationPreference(from: [store.defaults])
        #expect(restored?.mode == .selectedCity)
        #expect(restored?.place == tokyo)
        #expect(!SharedStore.shouldResolveCurrentLocation(for: restored))
    }

    @Test("共有ストア側の新しい設定を優先する")
    func sharedStoreTakesPrecedence() {
        let standard = Self.makeDefaults()
        let shared = Self.makeDefaults()
        defer {
            Self.clear(standard)
            Self.clear(shared)
        }
        let london = SavedPlace(name: "London", detail: "United Kingdom", latitude: 51.5072, longitude: -0.1276)
        let berlin = SavedPlace(name: "Berlin", detail: "Germany", latitude: 52.52, longitude: 13.405)
        SharedStore.savePrimaryLocation(
            PrimaryLocationPreference(mode: .selectedCity, place: london),
            to: [standard.defaults]
        )
        SharedStore.savePrimaryLocation(
            PrimaryLocationPreference(mode: .selectedCity, place: berlin),
            to: [shared.defaults]
        )

        let restored = SharedStore.primaryLocationPreference(
            from: [standard.defaults, shared.defaults]
        )
        #expect(restored?.place == berlin)
    }

    @Test("自動更新は破損値を残し正常な互換地点を更新する")
    func automaticRefreshPreservesInvalidValues() throws {
        let standard = Self.makeDefaults()
        let shared = Self.makeDefaults()
        defer { Self.clear(standard); Self.clear(shared) }
        let old = SavedPlace(name: "Old", detail: "Synthetic", latitude: 10, longitude: 10)
        let new = SavedPlace(name: "New", detail: "Synthetic", latitude: 20, longitude: 20)
        SharedStore.savePrimaryLocation(PrimaryLocationPreference(mode: .selectedCity, place: old), to: [standard.defaults, shared.defaults])
        let invalid = Data("broken".utf8)
        shared.defaults.set(invalid, forKey: SharedStore.primaryLocationPreferenceKey)
        standard.defaults.set("wrong type", forKey: SharedStore.lastPlaceKey)
        SharedStore.refreshPrimaryLocation(PrimaryLocationPreference(mode: .currentLocation, place: new), to: [standard.defaults, shared.defaults])
        #expect(shared.defaults.data(forKey: SharedStore.primaryLocationPreferenceKey) == invalid)
        #expect(standard.defaults.string(forKey: SharedStore.lastPlaceKey) == "wrong type")
        #expect(SharedStore.lastPlace(from: [shared.defaults]) == new)
        #expect(SharedStore.primaryLocationPreference(from: [standard.defaults])?.place == new)
    }

    @Test("不正座標は自動更新で残し明示選択では新しい地点を保存する")
    func invalidCoordinatesArePreservedUntilExplicitChoice() throws {
        let store = Self.makeDefaults()
        defer { Self.clear(store) }
        let invalid = SavedPlace(name: "Invalid", detail: "Synthetic", latitude: 200, longitude: 10)
        let selected = SavedPlace(name: "Selected", detail: "Synthetic", latitude: 20, longitude: 20)
        let bytes = try JSONEncoder().encode(PrimaryLocationPreference(mode: .selectedCity, place: invalid))
        store.defaults.set(bytes, forKey: SharedStore.primaryLocationPreferenceKey)
        SharedStore.refreshPrimaryLocation(PrimaryLocationPreference(mode: .selectedCity, place: selected), to: [store.defaults])
        #expect(store.defaults.data(forKey: SharedStore.primaryLocationPreferenceKey) == bytes)
        SharedStore.savePrimaryLocation(PrimaryLocationPreference(mode: .selectedCity, place: selected), to: [store.defaults])
        #expect(SharedStore.primaryLocationPreference(from: [store.defaults])?.place == selected)
    }

    @Test("地点が未設定・破損ならWidget用の地点を推測しない")
    func missingWidgetPlaceIsNotGuessed() {
        let store = Self.makeDefaults()
        defer { Self.clear(store) }
        #expect(SharedStore.lastPlaceIfAvailable(from: [store.defaults]) == nil)
        let invalid = Data("broken".utf8)
        store.defaults.set(invalid, forKey: SharedStore.lastPlaceKey)
        store.defaults.set(invalid, forKey: SharedStore.primaryLocationPreferenceKey)
        #expect(SharedStore.lastPlaceIfAvailable(from: [store.defaults]) == nil)
        #expect(store.defaults.data(forKey: SharedStore.lastPlaceKey) == invalid)
    }

    @Test("互換地点が読めない場合は有効なホーム設定を使う")
    func widgetPlaceFallsBackToValidPrimary() {
        let store = Self.makeDefaults()
        defer { Self.clear(store) }
        let city = SavedPlace(name: "City", detail: "Synthetic", latitude: 20, longitude: 20)
        SharedStore.savePrimaryLocation(PrimaryLocationPreference(mode: .selectedCity, place: city), to: [store.defaults])
        let invalid = Data("broken".utf8)
        store.defaults.set(invalid, forKey: SharedStore.lastPlaceKey)
        #expect(SharedStore.lastPlaceIfAvailable(from: [store.defaults]) == city)
        #expect(store.defaults.data(forKey: SharedStore.lastPlaceKey) == invalid)
    }

    @Test("共有の互換地点が壊れても共有ホームを古い標準地点より優先する")
    func validSharedHomeBeatsOlderStandardPlace() throws {
        let standard = Self.makeDefaults()
        let shared = Self.makeDefaults()
        defer { Self.clear(standard); Self.clear(shared) }
        let old = SavedPlace(name: "Old", detail: "Synthetic", latitude: 10, longitude: 10)
        let selected = SavedPlace(name: "Selected", detail: "Synthetic", latitude: 20, longitude: 20)
        SharedStore.savePrimaryLocation(PrimaryLocationPreference(mode: .selectedCity, place: old), to: [standard.defaults])
        SharedStore.savePrimaryLocation(PrimaryLocationPreference(mode: .selectedCity, place: selected), to: [shared.defaults])
        let invalid = Data("broken".utf8)
        shared.defaults.set(invalid, forKey: SharedStore.lastPlaceKey)
        #expect(SharedStore.lastPlaceIfAvailable(from: [standard.defaults, shared.defaults]) == selected)
        #expect(shared.defaults.data(forKey: SharedStore.lastPlaceKey) == invalid)
    }

    private struct TestDefaults {
        let suiteName: String
        let defaults: UserDefaults
    }

    private static func makeDefaults() -> TestDefaults {
        let suiteName = "PrimaryLocationPreferenceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return TestDefaults(suiteName: suiteName, defaults: defaults)
    }

    private static func clear(_ store: TestDefaults) {
        store.defaults.removePersistentDomain(forName: store.suiteName)
    }
}
