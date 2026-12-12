import Foundation

/// ホームとして使う地点の決め方。
///
/// 地点そのものとは別に保存しておくことで、都市を選んだ利用者の設定を
/// 次回起動時の測位結果で上書きしないようにする。
enum PrimaryLocationMode: String, Codable, Equatable {
    case currentLocation
    case selectedCity
}

/// ホーム地点と、その地点を選んだ方法を一組で永続化する値。
/// `lastPlaceKey` は旧バージョンと Widget の互換用に引き続き併記する。
struct PrimaryLocationPreference: Codable, Equatable {
    let mode: PrimaryLocationMode
    let place: SavedPlace
}

/// アプリとウィジェットで選択地点を共有するためのストア。
/// App Group が設定されていればそのコンテナを、なければ各ターゲットの
/// UserDefaults を使う(その場合ウィジェットは既定の東京にフォールバック)。
enum SharedStore {
    /// Signing & Capabilities で App Group を追加する場合はこの ID を使う
    static let appGroupID = "group.com.tkiyo1007.soradama"
    static let lastPlaceKey = "aurora.lastPlace"
    static let primaryLocationPreferenceKey = "aurora.primaryLocationPreference"
    static let unitsKey = "aurora.units"

    private static var stores: [UserDefaults] {
        var result: [UserDefaults] = [.standard]
        if let shared = UserDefaults(suiteName: appGroupID) {
            result.append(shared)
        }
        return result
    }

    /// 自動更新では、読み取れない保存値を修復と称して上書きしない。
    /// キーごとに確認し、正常な Widget 互換地点は引き続き更新する。
    static func refreshPrimaryLocation(_ place: SavedPlace, mode: PrimaryLocationMode) {
        refreshPrimaryLocation(PrimaryLocationPreference(mode: mode, place: place), to: stores)
    }

    static func refreshLastPlace(_ place: SavedPlace) {
        refreshLastPlace(place, to: stores)
    }

    static func refreshPrimaryLocation(_ preference: PrimaryLocationPreference, to stores: [UserDefaults]) {
        guard let primaryData = try? JSONEncoder().encode(preference),
              let placeData = try? JSONEncoder().encode(preference.place) else { return }
        for store in stores {
            if canRefreshPrimary(in: store) { store.set(primaryData, forKey: primaryLocationPreferenceKey) }
            if canRefreshPlace(in: store) { store.set(placeData, forKey: lastPlaceKey) }
        }
    }

    static func refreshLastPlace(_ place: SavedPlace, to stores: [UserDefaults]) {
        guard let data = try? JSONEncoder().encode(place) else { return }
        for store in stores where canRefreshPlace(in: store) { store.set(data, forKey: lastPlaceKey) }
    }

    private static func canRefreshPrimary(in store: UserDefaults) -> Bool {
        guard let value = store.object(forKey: primaryLocationPreferenceKey) else { return true }
        guard let data = value as? Data,
              let preference = try? JSONDecoder().decode(PrimaryLocationPreference.self, from: data) else { return false }
        return hasValidCoordinates(preference.place)
    }

    private static func canRefreshPlace(in store: UserDefaults) -> Bool {
        guard let value = store.object(forKey: lastPlaceKey) else { return true }
        guard let data = value as? Data,
              let place = try? JSONDecoder().decode(SavedPlace.self, from: data) else { return false }
        return hasValidCoordinates(place)
    }

    static func saveLastPlace(_ place: SavedPlace) {
        saveLastPlace(place, to: stores)
    }

    /// 旧版・Widget が読む地点に加え、選択方法も同時に保存する。
    static func savePrimaryLocation(_ place: SavedPlace, mode: PrimaryLocationMode) {
        savePrimaryLocation(
            PrimaryLocationPreference(mode: mode, place: place),
            to: stores
        )
    }

    static func primaryLocationPreference() -> PrimaryLocationPreference? {
        primaryLocationPreference(from: stores)
    }

    /// `nil` は選択方法を保存していない旧版利用者。
    /// 旧版だけは従来どおり起動時に現在地を試し、明示的に都市を選んだ人だけは測位しない。
    static func shouldResolveCurrentLocation(for preference: PrimaryLocationPreference?) -> Bool {
        preference?.mode != .selectedCity
    }

    /// 同期済みの固定都市だけは、Watch自身の測位で置き換えない。
    static func shouldResolveWatchLocation(hasReceivedSettings: Bool, place: SavedPlace) -> Bool {
        !hasReceivedSettings || place.isCurrentLocation
    }

    // MARK: - テスト可能な保存本体

    static func saveLastPlace(_ place: SavedPlace, to stores: [UserDefaults]) {
        guard let data = try? JSONEncoder().encode(place) else { return }
        for store in stores {
            store.set(data, forKey: lastPlaceKey)
        }
    }

    static func lastPlace() -> SavedPlace {
        lastPlace(from: stores)
    }

    static func lastPlace(from stores: [UserDefaults]) -> SavedPlace {
        lastPlaceIfAvailable(from: stores) ?? .fallback
    }

    /// Widget は未設定・破損時に既定都市を現在のホームと誤認しない。
    static func lastPlaceIfAvailable() -> SavedPlace? {
        lastPlaceIfAvailable(from: stores)
    }

    static func lastPlaceIfAvailable(from stores: [UserDefaults]) -> SavedPlace? {
        for store in stores.reversed() {
            if let data = store.data(forKey: lastPlaceKey),
               let place = try? JSONDecoder().decode(SavedPlace.self, from: data),
               hasValidCoordinates(place) {
                return place
            }
            // 共有側の互換地点だけが読めない場合も、共有側のホームを
            // 標準側の古い互換地点より先に確認する。
            if let preference = primaryLocationPreference(from: [store]) {
                return preference.place
            }
        }
        return nil
    }

    static func savePrimaryLocation(
        _ preference: PrimaryLocationPreference,
        to stores: [UserDefaults]
    ) {
        guard let data = try? JSONEncoder().encode(preference) else { return }
        for store in stores {
            store.set(data, forKey: primaryLocationPreferenceKey)
        }
        saveLastPlace(preference.place, to: stores)
    }

    static func primaryLocationPreference(
        from stores: [UserDefaults]
    ) -> PrimaryLocationPreference? {
        for store in stores.reversed() {
            if let data = store.data(forKey: primaryLocationPreferenceKey),
               let preference = try? JSONDecoder().decode(
                   PrimaryLocationPreference.self,
                   from: data
               ),
               hasValidCoordinates(preference.place) {
                return preference
            }
        }
        return nil
    }

    /// JSONとして読めても、破損した座標で他の保存先の正常な地点を隠さない。
    /// 読み取り時に修復保存はせず、旧形式のデータもそのまま残す。
    private static func hasValidCoordinates(_ place: SavedPlace) -> Bool {
        place.latitude.isFinite && place.longitude.isFinite
            && (-90...90).contains(place.latitude)
            && (-180...180).contains(place.longitude)
    }

    /// 気温の単位を保存する。ウィジェットや Watch でも同じ単位で表示するため、
    /// アプリ本体の UserDefaults だけでなく App Group にも書き込む。
    static func saveUnits(_ units: UnitSystem) {
        saveUnits(units, to: stores)
    }

    static func saveUnits(_ units: UnitSystem, to stores: [UserDefaults]) {
        for store in stores {
            store.set(units.rawValue, forKey: unitsKey)
        }
    }

    static func units() -> UnitSystem {
        units(from: stores)
    }

    static func units(from stores: [UserDefaults]) -> UnitSystem {
        for store in stores.reversed() {
            if let raw = store.string(forKey: unitsKey), let units = UnitSystem(rawValue: raw) {
                return units
            }
        }
        return .localeDefault
    }
}
