import Foundation

/// 気象庁「高解像度降水ナウキャスト」のタイル情報。
///
/// 以前は RainViewer を使っていたが、あちらは個人利用・教育利用に限られる
/// ライセンスだったため、商用利用が明示的に認められている気象庁のデータへ移した。
/// 副次的に、日本国内の解像度が大きく上がっている
/// (RainViewer はズームレベル7が上限だったのに対し、気象庁は10まで提供される)。
///
/// - 実況(N1): 5分刻みで過去3時間ぶん
/// - 予測(N2): 5分刻みで60分先まで
struct RadarFrame: Identifiable, Equatable {
    /// 解析の基準時刻 (yyyyMMddHHmmss・UTC)
    let baseTime: String
    /// このコマが表している時刻 (yyyyMMddHHmmss・UTC)
    let validTime: String
    let isForecast: Bool

    var id: String { "\(baseTime)-\(validTime)" }
    var date: Date { RadarService.parse(validTime) ?? .distantPast }
}

struct RadarService {
    struct TargetTime: Decodable, Sendable {
        let basetime: String
        let validtime: String
    }

    struct Frames {
        let items: [RadarFrame]
        let missingObservation: Bool
        let missingForecast: Bool
    }

    /// 気象庁ナウキャストが覆っているのは日本周辺だけ。
    /// 海外の地点でシートを開いても真っ暗な地図が出るだけなので、
    /// 呼び出し側でこれを見て「提供範囲外」と案内する。
    static func isCovered(latitude: Double, longitude: Double) -> Bool {
        (20.0...50.0).contains(latitude) && (118.0...150.0).contains(longitude)
    }

    /// 実況と予測をまとめて取得し、古い順に並べて返す。
    ///
    /// 一覧の順序に依存せず、時刻順にそろえてから間引く。
    /// また5分刻みのままだと実況だけで36コマになりアニメーションが冗長なので、
    /// 10分刻みへ間引いている。
    func fetchFrames() async throws -> Frames {
        try await fetchFrames { kind in try await Self.load(kind: kind) }
    }

    func fetchFrames(load: @escaping @Sendable (String) async throws -> [TargetTime]) async throws -> Frames {
        async let pastTask = Self.optionalLoad("N1", load: load)
        async let forecastTask = Self.optionalLoad("N2", load: load)
        let (pastResult, forecastResult) = await (pastTask, forecastTask)
        try Task.checkCancellation()
        let past = pastResult ?? []
        let forecast = forecastResult ?? []
        guard !past.isEmpty || !forecast.isEmpty else { throw URLError(.cannotLoadFromNetwork) }

        // 実況: 直近1時間ぶんを10分刻みで
        let recentPast = Array(past.sorted { $0.validtime > $1.validtime }.prefix(12))
            .enumerated()
            .filter { $0.offset % 2 == 0 }
            .map { RadarFrame(baseTime: $0.element.basetime, validTime: $0.element.validtime, isForecast: false) }
            .reversed()

        // 予測: 60分先までを10分刻みで
        let nowcast = forecast.sorted { $0.validtime > $1.validtime }
            .enumerated()
            .filter { $0.offset % 2 == 0 }
            .map { RadarFrame(baseTime: $0.element.basetime, validTime: $0.element.validtime, isForecast: true) }
            .reversed()

        let items = (Array(recentPast) + Array(nowcast)).sorted { a, b in
            if a.validTime != b.validTime { return a.validTime < b.validTime }
            if a.isForecast != b.isForecast { return !a.isForecast }
            return a.baseTime < b.baseTime
        }
        return Frames(items: items, missingObservation: past.isEmpty, missingForecast: forecast.isEmpty)
    }

    private static func optionalLoad(_ kind: String, load: @escaping @Sendable (String) async throws -> [TargetTime]) async -> [TargetTime]? {
        try? await load(kind)
    }

    private static func load(kind: String) async throws -> [TargetTime] {
        guard let url = URL(string: "https://www.jma.go.jp/bosai/jmatile/data/nowc/targetTimes_\(kind).json") else {
            throw URLError(.badURL)
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let times = try JSONDecoder().decode([TargetTime].self, from: data)
        // 壊れた時刻を昔のコマや不正なタイルURLとして扱わない。
        guard times.allSatisfy({ Self.parse($0.basetime) != nil && Self.parse($0.validtime) != nil }) else {
            throw URLError(.cannotParseResponse)
        }
        return times
    }

    // MARK: - 時刻の変換

    /// 気象庁の時刻文字列は UTC の yyyyMMddHHmmss。
    private static let timeParser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMddHHmmss"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    /// DateFormatter は空文字や桁足らずを渡されると nil ではなく
    /// 2000年1月1日を返してくる。気象庁側の形式が変わったときに
    /// 「2000年のコマ」が静かに並ぶことになるので、先に桁と文字種を確かめる。
    static func parse(_ string: String) -> Date? {
        guard string.utf8.count == 14, string.utf8.allSatisfy({ (48...57).contains($0) }),
              let date = timeParser.date(from: string), timeParser.string(from: date) == string else { return nil }
        return date
    }
}
