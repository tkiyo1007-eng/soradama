import Testing
import Foundation
import UIKit
import MapKit
@testable import AuroraWeather

/// 雨雲レーダー(気象庁ナウキャスト)まわり。
///
/// RainViewer から移す際に実測で分かった気象庁側の癖を固定しておく。
/// 特にズームレベルの扱いは、間違えても「200 が返るが中身は透明」という
/// 静かな壊れ方をするため、画面を見ても気づけない。
struct RadarTests {

    @MainActor
    @Test("取得失敗で古い雨雲オーバーレイを地図から外し再取得で入れ替える")
    func mapRemovesOldOverlayWhenFrameDisappears() throws {
        let old = RadarFrame(baseTime: "20261111000000", validTime: "20261111000000", isForecast: false)
        let fresh = RadarFrame(baseTime: "20261111001000", validTime: "20261111001000", isForecast: false)
        func view(_ frame: RadarFrame?) -> RadarMapView {
            RadarMapView(place: SavedPlace(name: "QA", detail: "", latitude: 37.1, longitude: 138.2), frame: frame,
                         onOverlayChange: { _, _ in }, onTileResult: { _, _, _, _ in })
        }
        let map = MKMapView()
        let coordinator = view(old).makeCoordinator()
        view(old).updateOverlay(on: map, coordinator: coordinator)
        #expect(map.overlays.count == 1)
        let oldOverlay = try #require(map.overlays.first as? JMANowcastTileOverlay)
        let oldGeneration = coordinator.generation
        view(nil).updateOverlay(on: map, coordinator: coordinator)
        #expect(map.overlays.isEmpty)
        #expect(coordinator.currentFrameID == nil)
        #expect(coordinator.generation != oldGeneration)
        view(fresh).updateOverlay(on: map, coordinator: coordinator)
        #expect(map.overlays.count == 1)
        let newOverlay = try #require(map.overlays.first as? JMANowcastTileOverlay)
        #expect(newOverlay !== oldOverlay)
        #expect(coordinator.currentFrameID == fresh.id)
    }

    @Test("順不同の実況・予測は時刻順になり、最新の実況から先へ進める")
    func unorderedFramesAreChronologicalAndKeepKinds() async throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss"
        let base = try #require(formatter.date(from: "20261107000000"))
        let observation = (0..<12).map { index in
            RadarService.TargetTime(basetime: formatter.string(from: base.addingTimeInterval(Double(index) * 300)),
                                    validtime: formatter.string(from: base.addingTimeInterval(Double(index) * 300)))
        }
        let forecast = (0...12).map { index in
            RadarService.TargetTime(basetime: observation.last!.basetime,
                                    validtime: formatter.string(from: base.addingTimeInterval(Double(11 + index) * 300)))
        }
        let result = try await RadarService().fetchFrames { kind in
            kind == "N1" ? observation.reversed() : forecast.reversed()
        }
        #expect(!result.missingObservation && !result.missingForecast)
        #expect(result.items.count == 13)
        #expect(result.items.map(\.date) == result.items.map(\.date).sorted())
        let latestObservation = try #require(result.items.lastIndex(where: { !$0.isForecast }))
        #expect(result.items[latestObservation].validTime == observation.last?.validtime)
        let laterAreForecasts = result.items.dropFirst(latestObservation + 1).allSatisfy { $0.isForecast }
        #expect(laterAreForecasts)
        #expect(result.items.last?.validTime == forecast.last?.validtime)
    }

    @Test("実況か予測の一方が失敗しても取得できたコマを残す")
    func partialFramesSurviveSourceFailure() async throws {
        let sample = RadarService.TargetTime(basetime: "20261107000000", validtime: "20261107001000")
        for missing in ["N1", "N2"] {
            let result = try await RadarService().fetchFrames { kind in
                if kind == missing { throw URLError(.timedOut) }
                return [sample]
            }
            #expect(result.items.count == 1)
            #expect(result.items[0].isForecast == (missing == "N1"))
            #expect(result.missingObservation == (missing == "N1"))
            #expect(result.missingForecast == (missing == "N2"))
        }
        let empty = try await RadarService().fetchFrames { kind in kind == "N1" ? [] : [sample] }
        #expect(empty.missingObservation && !empty.missingForecast)
        let both = try await RadarService().fetchFrames { _ in [sample] }
        #expect(both.items.count == 2 && !both.missingObservation && !both.missingForecast)
        await #expect(throws: (any Error).self) {
            try await RadarService().fetchFrames { _ in throw URLError(.timedOut) }
        }
        await #expect(throws: (any Error).self) {
            try await RadarService().fetchFrames { _ in [] }
        }
    }

    @Test("途中で切れた画像や破損したPNGは雨雲として扱わない")
    func rejectsIncompleteAndCorruptPNG() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        let png = try #require(image.pngData())
        let broken = png.dropLast(12)
        var corrupt = png
        corrupt[corrupt.startIndex + 20] ^= 1
        for zoom in [8, 9] {
            let path = MKTileOverlayPath(x: 452, y: 198, z: zoom, contentScaleFactor: 1)
            #expect(JMANowcastTileOverlay.processLoadedTile(data: png, error: nil, path: path).error == nil)
            for invalid in [Data(broken), Data(png.prefix(png.count / 2)), corrupt] {
                let result = JMANowcastTileOverlay.processLoadedTile(data: invalid, error: nil, path: path)
                #expect(result.data == nil && result.error != nil)
            }
        }
    }

    @Test("失敗タイルだけを追跡し同じタイルの回復後に警告を消す")
    func tileFailuresRecoverIndividually() {
        let a = RadarTileKey(MKTileOverlayPath(x: 452, y: 198, z: 9, contentScaleFactor: 1))
        let b = RadarTileKey(MKTileOverlayPath(x: 453, y: 198, z: 9, contentScaleFactor: 1))
        let highScale = RadarTileKey(MKTileOverlayPath(x: 452, y: 198, z: 9, contentScaleFactor: 2))
        let generation = UUID()
        var failures = RadarTileFailures()
        failures.begin(frameID: "frame-A", generation: generation)
        failures.record(frameID: "frame-A", generation: generation, key: a, failed: true)
        failures.record(frameID: "frame-A", generation: generation, key: b, failed: true)
        failures.record(frameID: "frame-A", generation: generation, key: highScale, failed: false)
        failures.record(frameID: "frame-A", generation: generation, key: a, failed: false)
        #expect(failures.hasFailures(for: "frame-A"))
        #expect(failures.failedKeys == [b])
        #expect(!failures.needsRecord(frameID: "frame-A", generation: generation, key: a, failed: false))
        failures.record(frameID: "frame-A", generation: generation, key: b, failed: false)
        #expect(!failures.hasFailures(for: "frame-A"))
    }

    @Test("画面を切り替えた後の古いフレームと旧オーバーレイを無視する")
    func staleFrameAndGenerationDoNotChangeFailures() {
        let key = RadarTileKey(MKTileOverlayPath(x: 452, y: 198, z: 9, contentScaleFactor: 1))
        let old = UUID(), current = UUID()
        var failures = RadarTileFailures()
        failures.begin(frameID: "A", generation: old)
        failures.record(frameID: "A", generation: old, key: key, failed: true)
        failures.begin(frameID: "B", generation: current)
        failures.record(frameID: "A", generation: old, key: key, failed: true)
        failures.record(frameID: "B", generation: old, key: key, failed: true)
        #expect(!failures.hasFailures(for: "B"))
        failures.record(frameID: "B", generation: current, key: key, failed: true)
        failures.record(frameID: "B", generation: old, key: key, failed: false)
        #expect(failures.hasFailures(for: "B"))
        let reopened = UUID()
        failures.begin(frameID: "A", generation: reopened)
        #expect(failures.hasFailures(for: "A"), "再表示時も未確認の失敗を消さない")
        failures.record(frameID: "A", generation: old, key: key, failed: false)
        #expect(failures.hasFailures(for: "A"), "古いオーバーレイの成功では消さない")
        failures.record(frameID: "A", generation: reopened, key: key, failed: false)
        #expect(!failures.hasFailures(for: "A"))
    }

    @Test("同じタイルで古い要求が後から完了しても採用しない")
    func lateAttemptsCannotOverrideLatest() {
        let a = RadarTileKey(MKTileOverlayPath(x: 452, y: 198, z: 9, contentScaleFactor: 1))
        let b = RadarTileKey(MKTileOverlayPath(x: 453, y: 198, z: 9, contentScaleFactor: 1))
        let tracker = RadarTileAttempts()
        let old = tracker.begin(a), other = tracker.begin(b), newer = tracker.begin(a)
        #expect(!tracker.finish(a, id: old))
        #expect(tracker.finish(b, id: other))
        #expect(tracker.finish(a, id: newer))
        #expect(!tracker.finish(a, id: old))
    }

    @Test("取得失敗と偶数ズームを維持し奇数ズームのみ切り出す")
    func loadedTileResultsPreserveErrorsAndEvenData() throws {
        let even = MKTileOverlayPath(x: 4, y: 6, z: 8, contentScaleFactor: 2)
        let odd = MKTileOverlayPath(x: 9, y: 13, z: 9, contentScaleFactor: 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let transparent = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { _ in }
        let original = try #require(transparent.pngData())
        let evenResult = JMANowcastTileOverlay.processLoadedTile(data: original, error: nil, path: even)
        #expect(evenResult.data == original && evenResult.error == nil)
        let networkError = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        let failed = JMANowcastTileOverlay.processLoadedTile(data: nil, error: networkError, path: odd)
        #expect(failed.data == nil && (failed.error as NSError?) === networkError)
        let noData = JMANowcastTileOverlay.processLoadedTile(data: nil, error: nil, path: odd)
        #expect(noData.data == nil && noData.error == nil)
        let invalid = Data([1, 2, 3])
        let corrupt = JMANowcastTileOverlay.processLoadedTile(data: invalid, error: nil, path: odd)
        #expect(corrupt.data == nil && (corrupt.error as NSError?)?.domain == "Soradama.RadarTile")
        let corruptEven = JMANowcastTileOverlay.processLoadedTile(data: invalid, error: nil, path: even)
        #expect(corruptEven.data == nil && (corruptEven.error as NSError?)?.domain == "Soradama.RadarTile")

        let overlay = JMANowcastTileOverlay(frame: RadarFrame(baseTime: "20261107000000", validTime: "20261107000500", isForecast: false))
        #expect(overlay.url(forTilePath: even).path.hasSuffix("/8/4/6.png"))
        #expect(overlay.url(forTilePath: odd).path.hasSuffix("/8/4/6.png"))
    }

    @Test("親タイルの4つの子区画はそれぞれ正しい位置と透明度を保つ")
    func childTilesPreserveQuadrants() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let parent = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            UIColor.green.setFill(); ctx.fill(CGRect(x: 2, y: 0, width: 2, height: 2))
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 2, width: 2, height: 2))
            // 右下は透明のまま。
        }
        let data = try #require(parent.pngData())
        for (x, y, expected) in [(0, 0, [255, 0, 0, 255]), (1, 0, [0, 255, 0, 255]),
                                  (0, 1, [0, 0, 255, 255]), (1, 1, [0, 0, 0, 0])] {
            let path = MKTileOverlayPath(x: 8 + x, y: 12 + y, z: 9, contentScaleFactor: 2)
            let processed = JMANowcastTileOverlay.processLoadedTile(data: data, error: nil, path: path)
            #expect(processed.error == nil)
            let child = try #require(processed.data)
            let image = try #require(UIImage(data: child)?.cgImage)
            #expect(image.width == 2 && image.height == 2)
            var pixels = [UInt8](repeating: 0, count: 2 * 2 * 4)
            let rendered = pixels.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: 2, height: 2,
                    bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: 2, height: 2))
                return true
            }
            #expect(rendered)
            #expect(Array(pixels.prefix(4)).map(Int.init) == expected)
        }
        #expect(JMANowcastTileOverlay.childTile(from: Data(), x: 0, y: 0) == nil)
        #expect(JMANowcastTileOverlay.childTile(from: data, x: -1, y: 0) == nil)
    }

    // MARK: - 提供範囲

    /// 気象庁のレーダーは日本周辺しか覆っていない。
    /// 範囲外の地点で真っ暗な地図を見せないための判定。
    @Test("日本国内は提供範囲に入る")
    func japanIsCovered() {
        #expect(RadarService.isCovered(latitude: 35.68, longitude: 139.76))  // 東京
        #expect(RadarService.isCovered(latitude: 26.21, longitude: 127.68))  // 那覇
        #expect(RadarService.isCovered(latitude: 43.06, longitude: 141.35))  // 札幌
    }

    /// パリは緯度48.85で日本と重なるため、経度も見ないと通ってしまう。
    @Test("海外は提供範囲から外れる")
    func overseasIsNotCovered() {
        #expect(!RadarService.isCovered(latitude: 48.85, longitude: 2.35))    // パリ(緯度は日本と同帯)
        #expect(!RadarService.isCovered(latitude: 40.71, longitude: -74.00))  // ニューヨーク
        #expect(!RadarService.isCovered(latitude: -33.87, longitude: 151.21)) // シドニー(経度は日本と同帯)
        #expect(!RadarService.isCovered(latitude: 1.35, longitude: 103.82))   // シンガポール
    }

    // MARK: - 時刻の解釈

    /// 配信文字列をUTCとして解釈し、画面側で地点の時刻に変換する。
    @Test("UTCの配信時刻は東京では翌日の午前5時55分になる")
    func timeStringIsParsedAsUTC() throws {
        let date = try #require(RadarService.parse("20260810205500"))

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)

        #expect(parts.year == 2026)
        #expect(parts.month == 8)
        #expect(parts.day == 11)
        #expect(parts.hour == 5)
        #expect(parts.minute == 55)
    }

    @Test("壊れた時刻文字列は nil になる")
    func invalidTimeStringIsNil() {
        #expect(RadarService.parse("") == nil)
        #expect(RadarService.parse("2026-08-10") == nil)
        #expect(RadarService.parse("20260230000000") == nil)
        #expect(RadarService.parse("20261301000000") == nil)
        #expect(RadarService.parse("20261107256000") == nil)
        #expect(RadarService.parse("٢٠٢٦١١٠٧٠٠٤٥٠٠") == nil)
        #expect(RadarService.parse("20240229001500") != nil)
    }

    // MARK: - フレーム

    @Test("実況と予測はフラグで区別できる")
    func frameKind() {
        let past = RadarFrame(baseTime: "20260810205000", validTime: "20260810205000", isForecast: false)
        let future = RadarFrame(baseTime: "20260810205000", validTime: "20260810215000", isForecast: true)
        #expect(!past.isForecast)
        #expect(future.isForecast)
        #expect(past.id != future.id, "基準時刻が同じでも表示時刻が違えば別のコマ")
        #expect(future.date > past.date)
    }
}
