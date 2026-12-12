import Testing
import Foundation
@testable import AuroraWeather

/// 天気キャッシュ(WeatherBundle)の保存形式。
/// UV 指数の欠測を nil で持てるようにした後も、1.8.5 以前が保存した「必ず数値」のキャッシュを
/// そのまま読めること、欠測が保存を経て 0 に化けないことを固定する。
struct WeatherBundleCodingTests {
    private func bundle(uvIndex: Double?) -> WeatherBundle {
        let date = Date(timeIntervalSince1970: 1_900_000)
        return WeatherBundle(
            fetchedAt: date,
            timeZoneID: "UTC",
            temperature: 20,
            apparentTemperature: 20,
            kind: .clear,
            isDay: true,
            humidity: 50,
            windSpeed: 3,
            windDirection: 180,
            pressure: 1013,
            uvIndex: uvIndex,
            visibility: 10_000,
            sunrise: date,
            sunset: date.addingTimeInterval(43_200),
            hours: [],
            days: []
        )
    }

    @Test("欠測のUVは保存しても 0 に化けず、キーごと省かれる")
    func missingUVRoundTrips() throws {
        let data = try JSONEncoder().encode(bundle(uvIndex: nil))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["uvIndex"] == nil)
        let decoded = try JSONDecoder().decode(WeatherBundle.self, from: data)
        #expect(decoded.uvIndex == nil)
    }

    @Test("数値のUVは 0 も含めて往復で保持する")
    func numericUVRoundTrips() throws {
        for value in [0.0, 2.5, 11.0] {
            let data = try JSONEncoder().encode(bundle(uvIndex: value))
            #expect(try JSONDecoder().decode(WeatherBundle.self, from: data).uvIndex == value)
        }
    }

    @Test("1.8.5 以前のキャッシュ(uvIndex が必ず数値)はそのまま読める")
    func legacyCacheDecodes() throws {
        var json = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(bundle(uvIndex: 3))) as? [String: Any]
        )
        // 旧版が書いた JSON と同じ形(uvIndex キーが数値で存在する)であることを確かめてから読む
        #expect(json["uvIndex"] as? Double == 3)
        // 旧版は欠測を 0 で保存していた。それも 0 として読める(キャッシュの期限 6 時間で入れ替わる)
        json["uvIndex"] = 0
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(WeatherBundle.self, from: data).uvIndex == 0)
    }

    @Test("旧形式の予報を読み、欠けた時刻と日付を保存後も補わない")
    func legacyForecastWithGapsRoundTrips() throws {
        // JSONEncoder に依存しない固定データ。日時は Foundation の基準日からの秒数。
        let legacyJSON = """
        {"fetchedAt":1900000,"timeZoneID":"UTC","temperature":20,
         "apparentTemperature":19,"kind":"clear","isDay":true,"humidity":50,
         "windSpeed":3,"windDirection":180,"pressure":1013,"uvIndex":2,
         "visibility":10000,"sunrise":1900000,"sunset":1943200,
         "hours":[
           {"id":0,"date":1900000,"temperature":20,"kind":"clear","isDay":true,"precipitationProbability":10},
           {"id":2,"date":1907200,"temperature":22,"kind":"cloudy","isDay":true,"precipitationProbability":30}],
         "days":[
           {"id":0,"date":1900000,"kind":"clear","tempMax":24,"tempMin":14,"precipitationProbability":10},
           {"id":2,"date":2072800,"kind":"cloudy","tempMax":26,"tempMin":16,"precipitationProbability":30}]}
        """
        let input = Data(legacyJSON.utf8)
        let decoded = try JSONDecoder().decode(WeatherBundle.self, from: input)
        #expect(decoded.hours.map(\.id) == [0, 2])
        #expect(decoded.hours.map(\.temperature) == [20, 22])
        #expect(decoded.hours[1].date.timeIntervalSince(decoded.hours[0].date) == 7200)
        #expect(decoded.days.map(\.id) == [0, 2])
        #expect(decoded.days.map(\.tempMax) == [24, 26])
        #expect(decoded.days[1].date.timeIntervalSince(decoded.days[0].date) == 172800)
        #expect(decoded.todayMax == nil)
        #expect(decoded.todayMin == nil)

        let output = try JSONEncoder().encode(decoded)
        let originalObject = try #require(JSONSerialization.jsonObject(with: input) as? NSDictionary)
        let roundTrippedObject = try #require(JSONSerialization.jsonObject(with: output) as? NSDictionary)
        #expect(originalObject.isEqual(roundTrippedObject))
    }
}
