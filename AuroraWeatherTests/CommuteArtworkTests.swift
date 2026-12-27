import Testing
import SwiftUI
@testable import AuroraWeather

/// WidgetKit用に一度だけ合成し、アプリと同じ軽量な静止画を使う。
/// 再生成時は SORADAMA_RENDER_COMMUTE に出力先のディレクトリを指定。
@MainActor
struct CommuteArtworkTests {
    @Test("4つの景色には静止画があり、標準は従来の空色")
    func seasonalArt() throws {
        #expect(CommuteTheme.standard.artwork == nil)
        for theme in [CommuteTheme.spring, .summer, .autumn, .winter] {
            let name = try #require(theme.artwork)
            let image = try #require(UIImage(named: name))
            #expect(image.size.width >= 360 && image.size.height >= 316)
        }
    }

    @Test func renderScenery() throws {
        guard let directory = ProcessInfo.processInfo.environment["SORADAMA_RENDER_COMMUTE"] else { return }
        let designs: [(String, String, String, TimeOfDay)] = [
            ("Spring", "OrbShoreDawn", "2026-04-11", .dawn),
            ("Summer", "OrbShoreDay", "2026-07-15", .day),
            ("Autumn", "OrbShoreDusk", "2026-09-22", .dusk),
            ("Winter", "DecemberPrismLakeDawn", "2026-12-27", .dawn)
        ]
        for (season, image, date, time) in designs {
            let winter = season == "Winter"
            let sky = DailyOrb(dateKey: date, kind: .clear, tempMax: 18, tempMin: 8,
                               humidity: 50, precipProbability: nil, placeName: "", timeOfDay: time)
            let scene = ZStack(alignment: .leading) {
                Image(decorative: image)
                    .resizable().scaledToFill()
                    .frame(width: winter ? 182 : 320, height: 158)
                    .scaleEffect(x: winter ? -1 : 1, y: 1)
                if !winter {
                    OrbView(orb: sky, size: 88, animated: false)
                        .shadow(color: .black.opacity(0.55), radius: 8, y: 9)
                        .padding(.leading, 17)
                }
            }
            .frame(width: 180, height: 158, alignment: .leading).clipped()
            let renderer = ImageRenderer(content: scene)
            renderer.scale = 3
            let data = try #require(renderer.uiImage?.jpegData(compressionQuality: 0.9))
            let output = URL(fileURLWithPath: directory).appendingPathComponent("Commute\(season).jpg")
            try data.write(to: output, options: .atomic)
        }
    }
}
