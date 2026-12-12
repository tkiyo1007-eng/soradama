import Foundation
import Testing
@testable import AuroraWeather

struct UnitPersistenceTests {
    @Test("単位は既存形式で両保存先へ保存し、共有先の値を優先して読む")
    func savesAndRestoresUnits() throws {
        let names = (0..<2).map { _ in "UnitPersistenceTests.\(UUID().uuidString)" }
        let stores = try names.map { try #require(UserDefaults(suiteName: $0)) }
        defer { for (store, name) in zip(stores, names) { store.removePersistentDomain(forName: name) } }

        #expect(SharedStore.units(from: stores) == .localeDefault)
        SharedStore.saveUnits(.fahrenheit, to: stores)
        #expect(stores.map { $0.string(forKey: SharedStore.unitsKey) } == ["fahrenheit", "fahrenheit"])
        #expect(SharedStore.units(from: stores) == .fahrenheit)

        stores[0].set("celsius", forKey: SharedStore.unitsKey)
        #expect(SharedStore.units(from: stores) == .fahrenheit)
        stores[1].set("unrecognized", forKey: SharedStore.unitsKey)
        #expect(SharedStore.units(from: stores) == .celsius)
        #expect(stores[1].string(forKey: SharedStore.unitsKey) == "unrecognized")
        SharedStore.saveUnits(.celsius, to: stores)
        #expect(stores.map { $0.string(forKey: SharedStore.unitsKey) } == ["celsius", "celsius"])
    }
}
