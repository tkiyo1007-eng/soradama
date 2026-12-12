import Foundation
import Testing
@testable import AuroraWeather

struct WeatherDiskCacheTests {
    @Test("地点ごとの保存天気は時刻を検証し、異常な地点を他の地点に影響させない")
    func loadsOnlyValidTimestampsWithoutModifyingDisk() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("soradama-cache-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("weather-cache.json")
        let now = Date(timeIntervalSince1970: 2_000_000)
        let input = [
            "valid": bundle(at: now.addingTimeInterval(-60), temperature: 20),
            "future-boundary": bundle(at: now.addingTimeInterval(1800), temperature: 21),
            "future-invalid": bundle(at: now.addingTimeInterval(1801), temperature: 22),
            "expired": bundle(at: now.addingTimeInterval(-WeatherSnapshotCache.maximumAge), temperature: 23),
            "current-location": bundle(at: now, temperature: 24),
            "invalid-zone": bundle(at: now, temperature: 25, timeZoneID: "Invalid/Zone")
        ]
        let original = try JSONEncoder().encode(input)
        try original.write(to: file)
        let cache = WeatherCache(fileURL: file)
        let loaded = await cache.load(now: now)
        #expect(Set(loaded.keys) == Set(["valid", "future-boundary"]))
        #expect(loaded["valid"]?.temperature == 20)
        #expect(loaded["future-boundary"]?.temperature == 21)
        #expect(try Data(contentsOf: file) == original)
    }

    private func bundle(at date: Date, temperature: Double, timeZoneID: String = "UTC") -> WeatherBundle {
        WeatherBundle(fetchedAt: date, timeZoneID: timeZoneID, temperature: temperature,
                      apparentTemperature: temperature, kind: .clear, isDay: true,
                      humidity: 50, windSpeed: 3, windDirection: 180, pressure: 1013,
                      uvIndex: 2, visibility: 10_000, sunrise: date,
                      sunset: date.addingTimeInterval(43_200), hours: [], days: [])
    }
}
