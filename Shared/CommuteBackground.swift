#if os(iOS)
import SwiftUI

extension CommuteTheme {
    var artwork: String? {
        switch self {
        case .standard: nil
        case .spring: "CommuteSpring"
        case .summer: "CommuteSummer"
        case .autumn: "CommuteAutumn"
        case .winter: "CommuteWinter"
        }
    }
}

/// 設定の見本とホーム画面の両方で同じ背景を使用。景色は予報と別に選べる。
struct CommuteBackground: View {
    let theme: CommuteTheme
    let weather: WeatherBundle

    var body: some View {
        if let name = theme.artwork {
            GeometryReader { size in
                let ink = Color(red: 0.042, green: 0.084, blue: 0.16)
                ZStack(alignment: .leading) {
                    ink
                    Image(decorative: name).resizable().scaledToFill()
                        .frame(width: size.size.width * 0.53, height: size.size.height)
                        .clipped()
                    LinearGradient(stops: [
                        .init(color: ink.opacity(0.03), location: 0.26),
                        .init(color: ink.opacity(0.76), location: 0.38),
                        .init(color: ink, location: 0.53)
                    ], startPoint: .leading, endPoint: .trailing)
                }
            }
        } else {
            LinearGradient(colors: weather.kind.skyColors(isDay: weather.isDay),
                           startPoint: .top, endPoint: .bottom)
                .overlay(.black.opacity(0.28))
        }
    }
}
#endif
