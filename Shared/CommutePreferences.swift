#if os(iOS)
import Foundation

enum CommuteTheme: String, CaseIterable, Codable {
    case standard, spring, summer, autumn, winter
}

/// 中サイズの「現在の天気」だけで使う。設定を一組で保存し、既存の地点や単位に触れない。
struct CommutePreferences: Codable, Equatable {
    static let storageKey = "soradama.commuteWidget.v1"

    var first: Int = 8
    var second: Int = 18
    var theme: CommuteTheme = .standard

    var isValid: Bool {
        (0...23).contains(first) && (0...23).contains(second) && first != second
    }

    static func load(from defaults: UserDefaults? = UserDefaults(suiteName: SharedStore.appGroupID)) -> Self {
        guard let data = defaults?.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.isValid else { return Self() }
        return value
    }

    @discardableResult
    func save(to defaults: UserDefaults? = UserDefaults(suiteName: SharedStore.appGroupID)) -> Bool {
        guard let defaults, isValid, let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.storageKey)
        return defaults.data(forKey: Self.storageKey) == data
    }
}
#endif
