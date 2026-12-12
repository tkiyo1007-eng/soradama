import SwiftUI
import MapKit
import ImageIO
import UniformTypeIdentifiers
import zlib

// MARK: - 雨雲レーダーシート

struct RadarSheet: View {
    let place: SavedPlace
    /// 地点のタイムゾーン(コマの時刻表示に使う。端末TZだと海外都市でズレる)
    var timeZone: TimeZone = .current
    var isDay = false
    var fetchFrames: () async throws -> RadarService.Frames = { try await RadarService().fetchFrames() }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var frames: [RadarFrame] = []
    @State private var frameIndex = 0
    @State private var isPlaying = false
    @State private var loadFailed = false
    @State private var isLoading = false
    @State private var missingObservation = false
    @State private var missingForecast = false
    @State private var tileFailures = RadarTileFailures()

    private var currentFrame: RadarFrame? {
        frames.indices.contains(frameIndex) ? frames[frameIndex] : nil
    }

    static func accessibilityValue(for frame: RadarFrame?, timeZone: TimeZone) -> String {
        guard let frame else { return "" }
        let frameKind = frame.isForecast ? String(localized: "予測") : String(localized: "実況")
        return "\(frame.date.yearMonthDayLabel(in: timeZone))、\(frame.date.timeLabel(in: timeZone))、\(frameKind)"
    }

    /// 気象庁ナウキャストは日本周辺しか覆っていない
    private var isCovered: Bool {
        RadarService.isCovered(latitude: place.latitude, longitude: place.longitude)
    }

    private var radarMap: some View {
        RadarMapView(
                place: place,
                frame: currentFrame,
                onOverlayChange: { frameID, generation in
                    tileFailures.begin(frameID: frameID, generation: generation)
                },
                onTileResult: { frameID, generation, key, failed in
                    if tileFailures.needsRecord(frameID: frameID, generation: generation, key: key, failed: failed) {
                        tileFailures.record(frameID: frameID, generation: generation, key: key, failed: failed)
                    }
                }
            )
            // 警告の表示・非表示で地図の大きさを変えない。
            // 地図が縮むと、失敗したタイルが再取得されず警告が残る場合がある。
            .overlay(alignment: .top) {
                if let frame = currentFrame, tileFailures.hasFailures(for: frame.id) {
                    Text("雨雲の一部を表示できない場合があります")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(.regularMaterial)
                        .accessibilityIdentifier("radar.tile.warning")
                }
            }
    }

    @ViewBuilder private var radarBottom: some View {
        Group {
            if !isCovered { outOfRangeBanner }
            else if loadFailed { failedBanner }
            else if frames.isEmpty {
                ProgressView("レーダーを読み込み中…")
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .padding(.bottom, 40)
            } else { controls }
        }
        .frame(maxWidth: .infinity)
        .background(.background)
    }

    @ViewBuilder private var radarSource: some View {
        if isCovered {
            Link(destination: DataAttribution.jmaRadar) {
                Text("出典: 気象庁（一部画像を加工）")
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("出典: 気象庁 高解像度降水ナウキャスト"))
            .accessibilityHint(Text("表示のため、空玉が一部の画像を分割・加工しています。"))
            .padding(.horizontal, 12)
            .background(.ultraThinMaterial)
        }
    }

    private var radarHeader: some View {
        VStack(spacing: 0) {
            Text("選択地点：\(place.name)")
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .accessibilityIdentifier("radar.selectedPlace")
            radarSource
        }
        .background(.background)
    }

    var body: some View {
        NavigationStack {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    GeometryReader { geometry in
                        ScrollView {
                            VStack(spacing: 0) {
                                radarHeader
                                radarMap
                                    .frame(height: max(300, geometry.size.height * 0.58))
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    // 地図が画面下まで届くときも、左右から操作欄まで縦にスクロールできる。
                                    .padding(.horizontal, 24)
                                    .background(.background)
                                radarBottom
                            }
                        }
                    }
                } else {
                    radarMap
                        .safeAreaInset(edge: .bottom, spacing: 0) { radarBottom }
                        .safeAreaInset(edge: .top, spacing: 0) { radarHeader }
                }
            }
            .navigationTitle("雨雲レーダー")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
        .tint(isDay ? DaylightPalette.accent : .accentColor)
        .environment(\.colorScheme, isDay ? .light : .dark)
        .task { await load() }
        .task(id: isPlaying) {
            guard isPlaying else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 650_000_000)
                if Task.isCancelled { return }
                guard !frames.isEmpty else { continue }
                frameIndex = (frameIndex + 1) % frames.count
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if missingObservation {
                Text("雨雲の実況を取得できませんでした")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            if missingForecast {
                Text("雨雲の予測を取得できませんでした")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            if missingObservation || missingForecast {
                Button("再試行") { Task { await load() } }
                    .buttonStyle(.bordered)
                    .disabled(isLoading)
            }
            if let frame = currentFrame {
                VStack(spacing: 4) {
                    Text(frame.date.yearMonthDayLabel(in: timeZone))
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("radar.frame.date")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            frameTime(frame)
                            frameKind(frame)
                        }.fixedSize(horizontal: true, vertical: false)
                        VStack(spacing: 4) {
                            frameTime(frame)
                            frameKind(frame)
                        }
                    }
                }
            }
            if frames.count > 1 {
                HStack(spacing: 14) {
                    Button {
                        isPlaying.toggle()
                        Haptics.selection()
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .background(.thinMaterial, in: Circle())
                    }
                    .accessibilityLabel(Text(isPlaying
                        ? String(localized: "一時停止")
                        : String(localized: "再生")))

                    Slider(
                        value: Binding(
                            get: { Double(frameIndex) },
                            set: { frameIndex = Int($0.rounded()); isPlaying = false }
                        ),
                        in: 0...Double(frames.count - 1),
                        step: 1
                    )
                    .accessibilityLabel("時刻の選択")
                    .accessibilityValue(Text(Self.accessibilityValue(for: currentFrame, timeZone: timeZone)))
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func frameTime(_ frame: RadarFrame) -> some View {
        Text(frame.date.timeLabel(in: timeZone))
            .font(.headline.monospacedDigit())
            .fixedSize(horizontal: true, vertical: false)
    }

    private func frameKind(_ frame: RadarFrame) -> some View {
        Text(frame.isForecast ? String(localized: "予測") : String(localized: "実況"))
            .font(.caption.weight(.bold))
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                (frame.isForecast ? Color.orange : Color.blue).opacity(0.25),
                in: Capsule()
            )
    }

    private var outOfRangeBanner: some View {
        VStack(spacing: 8) {
            Image(systemName: "globe.asia.australia")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("この地域の雨雲レーダーはありません")
                .font(.callout.weight(.medium))
            Text("雨雲レーダーは気象庁のデータを使っているため、\n日本とその周辺だけに対応しています")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.bottom, 40)
    }

    private var failedBanner: some View {
        VStack(spacing: 10) {
            Text("レーダーデータを取得できませんでした")
                .font(.callout)
            Button("再試行") {
                loadFailed = false
                Task { await load() }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.bottom, 40)
    }

    private func load() async {
        guard isCovered, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await fetchFrames()
            frames = result.items
            if frames.count < 2 { isPlaying = false }
            missingObservation = result.missingObservation
            missingForecast = result.missingForecast
            loadFailed = false
            // 最新の実況フレームから開始
            frameIndex = max(frames.lastIndex(where: { !$0.isForecast }) ?? 0, 0)
        } catch {
            // 以前のコマを残すと、日時の表示が消えた地図に古い雨雲だけが残る。
            frames = []
            frameIndex = 0
            isPlaying = false
            loadFailed = true
        }
    }
}

// MARK: - MapKit ラッパー

struct RadarTileKey: Hashable {
    let x: Int
    let y: Int
    let z: Int
    let scale: CGFloat

    init(_ path: MKTileOverlayPath) {
        x = path.x; y = path.y; z = path.z; scale = path.contentScaleFactor
    }
}

/// フレームごとの失敗を保持し、現在のオーバーレイの結果だけで更新する。
struct RadarTileFailures {
    private(set) var frameID: String?
    private(set) var generation: UUID?
    private var failuresByFrame: [String: Set<RadarTileKey>] = [:]

    var failedKeys: Set<RadarTileKey> {
        guard let frameID else { return [] }
        return failuresByFrame[frameID] ?? []
    }

    mutating func begin(frameID: String?, generation: UUID) {
        self.frameID = frameID
        self.generation = generation
    }

    mutating func record(frameID: String, generation: UUID, key: RadarTileKey, failed: Bool) {
        guard self.frameID == frameID, self.generation == generation else { return }
        var keys = failuresByFrame[frameID] ?? []
        if failed {
            keys.insert(key)
        } else {
            keys.remove(key)
        }
        if keys.isEmpty { failuresByFrame.removeValue(forKey: frameID) }
        else { failuresByFrame[frameID] = keys }
    }

    func needsRecord(frameID: String, generation: UUID, key: RadarTileKey, failed: Bool) -> Bool {
        self.frameID == frameID && self.generation == generation && failedKeys.contains(key) != failed
    }

    func hasFailures(for frameID: String) -> Bool {
        self.frameID == frameID && !failedKeys.isEmpty
    }
}

/// 同じタイルの古い要求が遅れて完了しても、最新の結果を上書きしない。
final class RadarTileAttempts {
    private let lock = NSLock()
    private var latest: [RadarTileKey: UUID] = [:]

    func begin(_ key: RadarTileKey) -> UUID {
        lock.lock(); defer { lock.unlock() }
        let id = UUID()
        latest[key] = id
        return id
    }

    func finish(_ key: RadarTileKey, id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard latest[key] == id else { return false }
        latest.removeValue(forKey: key)
        return true
    }
}

/// 気象庁ナウキャストのタイルを供給するオーバーレイ。
///
/// 気象庁はズームレベル4・6・8・10 の**偶数だけ**を配信していて、
/// 奇数を要求すると 200 が返るのに中身は完全に透明な PNG になる。
/// 奇数ズームでは1段下の親タイルを取得し、要求された子区画を切り出す。
final class JMANowcastTileOverlay: MKTileOverlay {
    private let baseTime: String
    private let validTime: String
    private let onTileResult: (@Sendable (RadarTileKey, Bool) -> Void)?
    private let attempts = RadarTileAttempts()

    init(frame: RadarFrame, onTileResult: (@Sendable (RadarTileKey, Bool) -> Void)? = nil) {
        baseTime = frame.baseTime
        validTime = frame.validTime
        self.onTileResult = onTileResult
        super.init(urlTemplate: nil)
        tileSize = CGSize(width: 256, height: 256)
        canReplaceMapContent = false
        minimumZ = 4
        maximumZ = 10
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        var z = path.z
        var x = path.x
        var y = path.y
        if !z.isMultiple(of: 2) {
            z -= 1
            x /= 2
            y /= 2
        }
        let string = "https://www.jma.go.jp/bosai/jmatile/data/nowc/"
            + "\(baseTime)/none/\(validTime)/surf/hrpns/\(z)/\(x)/\(y).png"
        return URL(string: string)!
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping @Sendable (Data?, Error?) -> Void) {
        // MapKitの標準ローダーと同じURLSession・エラー処理を使い、追加通信はしない。
        let notifyResult = onTileResult
        let key = RadarTileKey(path)
        let attempt = attempts.begin(key)
        let attempts = attempts
        super.loadTile(at: path) { data, error in
            let processed = Self.processLoadedTile(data: data, error: error, path: path)
            if attempts.finish(key, id: attempt) {
                notifyResult?(key, processed.data == nil || processed.error != nil)
            }
            result(processed.data, processed.error)
        }
    }

    /// 標準ローダーの結果を変換する。通信失敗と欠測はそのまま返す。
    static func processLoadedTile(data: Data?, error: Error?, path: MKTileOverlayPath) -> (data: Data?, error: Error?) {
        guard error == nil, let data else { return (data, error) }
        // ImageIO may produce an image from a truncated PNG; verify the PNG chunks first.
        guard isCompletePNG(data) else {
            return (nil, NSError(domain: "Soradama.RadarTile", code: 1))
        }
        if path.z.isMultiple(of: 2) {
            // 標準ローダーはHTTPエラーの本文をエラーなしで返す場合がある。
            // 画像として読めない本文を正常なタイルとして扱わない。
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
                return (nil, NSError(domain: "Soradama.RadarTile", code: 1))
            }
            return (data, nil)
        }
        guard let child = childTile(from: data, x: path.x, y: path.y) else {
            return (nil, NSError(domain: "Soradama.RadarTile", code: 1))
        }
        return (child, nil)
    }

    /// Validate chunk bounds and checksums before ImageIO accepts partial image data.
    private static func isCompletePNG(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return false }
        func uint32(_ offset: Int) -> UInt32 {
            bytes[offset..<(offset + 4)].reduce(0) { ($0 << 8) | UInt32($1) }
        }
        var position = 8
        var first = true
        var hasImageData = false
        while position <= bytes.count - 12 {
            let length = Int(uint32(position))
            guard length <= bytes.count - position - 12, length <= Int(UInt32.max) - 4 else { return false }
            let type = Array(bytes[(position + 4)..<(position + 8)])
            if first && (type != [73, 72, 68, 82] || length != 13) { return false }
            first = false
            let checksum = bytes.withUnsafeBytes { buffer in
                crc32(0, buffer.baseAddress!.assumingMemoryBound(to: Bytef.self).advanced(by: position + 4), uInt(length + 4))
            }
            guard UInt32(checksum) == uint32(position + 8 + length) else { return false }
            if type == [73, 68, 65, 84] { hasImageData = true }
            position += length + 12
            if type == [73, 69, 78, 68] {
                return length == 0 && hasImageData && position == bytes.count
            }
        }
        return false
    }

    /// 親画像の左上を(0,0)とし、要求された4つの子区画の1つを返す。
    static func childTile(from data: Data, x: Int, y: Int) -> Data? {
        guard x >= 0, y >= 0,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width >= 2, image.height >= 2,
              image.width.isMultiple(of: 2), image.height.isMultiple(of: 2)
        else { return nil }
        let width = image.width / 2
        let height = image.height / 2
        let rect = CGRect(x: (x % 2) * width, y: (y % 2) * height, width: width, height: height)
        guard let crop = image.cropping(to: rect) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, crop, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

struct RadarMapView: UIViewRepresentable {
    let place: SavedPlace
    let frame: RadarFrame?
    let onOverlayChange: (String?, UUID) -> Void
    let onTileResult: (String, UUID, RadarTileKey, Bool) -> Void

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.pointOfInterestFilter = .excludingAll
        map.showsCompass = false
        let coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        map.region = MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 2.4, longitudeDelta: 2.4)
        )

        let pin = MKPointAnnotation()
        pin.coordinate = coordinate
        pin.title = place.name
        map.addAnnotation(pin)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        map.overrideUserInterfaceStyle = context.environment.colorScheme == .light ? .light : .dark
        updateOverlay(on: map, coordinator: context.coordinator)
    }

    func updateOverlay(on map: MKMapView, coordinator: Coordinator) {
        coordinator.onOverlayChange = onOverlayChange
        coordinator.onTileResult = onTileResult
        guard coordinator.currentFrameID != frame?.id else { return }
        coordinator.currentFrameID = frame?.id
        let generation = UUID()
        coordinator.generation = generation
        let newFrameID = frame?.id
        DispatchQueue.main.async { [weak coordinator] in
            guard let coordinator, coordinator.generation == generation else { return }
            coordinator.onOverlayChange(newFrameID, generation)
        }

        map.removeOverlays(map.overlays)
        if let frame {
            let frameID = frame.id
            let overlay = JMANowcastTileOverlay(frame: frame) { [weak coordinator] key, failed in
                DispatchQueue.main.async {
                    guard let coordinator, coordinator.generation == generation else { return }
                    coordinator.onTileResult(frameID, generation, key, failed)
                }
            }
            map.addOverlay(overlay, level: .aboveRoads)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onOverlayChange: onOverlayChange, onTileResult: onTileResult) }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var currentFrameID: String?
        var generation = UUID()
        var onOverlayChange: (String?, UUID) -> Void
        var onTileResult: (String, UUID, RadarTileKey, Bool) -> Void

        init(onOverlayChange: @escaping (String?, UUID) -> Void, onTileResult: @escaping (String, UUID, RadarTileKey, Bool) -> Void) {
            self.onOverlayChange = onOverlayChange
            self.onTileResult = onTileResult
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay {
                let renderer = MKTileOverlayRenderer(tileOverlay: tile)
                renderer.alpha = 0.7
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}
