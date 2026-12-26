import SwiftUI

struct WinterSky: View {
    let weather: WeatherBundle

    var at: Date?
    var winter = true

    var body: some View {
        let light = SkyLight(weather, at: at)
        LinearGradient(colors: light.backdrop(winter: winter), startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                LinearGradient(stops: [
                    .init(color: Color(red: 0.025, green: 0.10, blue: 0.21).opacity(0.53), location: 0),
                    .init(color: .clear, location: 0.29),
                    .init(color: light.reflection.opacity(0.12), location: 0.7),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
    }
}

extension WinterDayScene {
    // 霜と氷の反射に色が乗りすぎる三景だけ、白樺の自然な白に寄せる。
    var imageSaturation: Double {
        switch self {
        case .lake: 0.76
        case .frost, .windowLight: 0.84
        case .birch: 1
        }
    }

    /// 日の出後15分は桃色を保ち、残り45分で元の青に戻す。
    @MainActor func dawnOpacity(for weather: WeatherBundle, at now: Date) -> Double {
        let elapsed = now.timeIntervalSince(weather.sunrise)
        let hour: TimeInterval = 60 * 60
        guard self == .lake, weather.kind == .clear, weather.isDay,
              (0..<hour).contains(elapsed), now < weather.sunset,
              weather.sunset.timeIntervalSinceReferenceDate.isFinite,
              let zone = TimeZone(identifier: weather.timeZoneID),
              SunArcView.canShowDaylightProgress(sunrise: weather.sunrise, sunset: weather.sunset,
                                                 now: now, timeZone: zone) else { return 0 }
        return min(1, (hour - elapsed) / (45 * 60))
    }
}

struct WinterDayOrbView: View {
    let scene: WinterDayScene
    let dawnOpacity: Double
    @Environment(\.dynamicTypeSize) private var textSize

    private var title: LocalizedStringKey {
        switch scene {
        case .frost: "窓に咲く霜"
        case .lake: "薄氷のプリズム"
        case .windowLight: "霧氷と窓あかり"
        case .birch: "白樺の木漏れ日"
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            Image(scene.rawValue)
                .resizable()
                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                .overlay {
                    if dawnOpacity > 0 {
                        Image(.decemberPrismLakeDawn)
                            .resizable()
                            .opacity(dawnOpacity)
                    }
                }
                // 光源、反射、影が一枚に収まる風景には別のガラスを重ねない。
                .saturation(scene.imageSaturation)
                .frame(maxWidth: textSize.isAccessibilitySize ? 208 : 520)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { caption }.fixedSize()
                VStack(spacing: 2) { caption }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 18)
            .padding(.bottom, 11)
            .accessibilityElement(children: .combine)
            .accessibilityValue(dawnOpacity > 0 ? Text("朝焼けの空") : Text(verbatim: ""))
            .accessibilityIdentifier("weather.winterDayScene")
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var caption: some View {
        Text("12月の風景").font(.caption)
        Text(title).font(.subheadline.weight(.semibold))
    }
}

/// A photographic orb and a shore lit for the forecast displayed above it.
struct ForecastOrbScene: View {
    let appearance: ForecastOrbAppearance
    let isWinter: Bool
    let light: SkyLight
    let wind: Double
    let intensity: WeatherBundle.RainIntensity?
    var rainOrSnow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    private var shore: OrbShore {
        OrbShore(kind: appearance.kind, time: appearance.timeOfDay)
    }

    private var artwork: String {
        guard isWinter else { return shore.rawValue }
        switch (appearance.kind, appearance.timeOfDay) {
        case (.clear, .night): return "WinterWindowNight"
        case (.partlyCloudy, .day): return "WinterWindowDay"
        case (.snow, _): return "WinterWindowSnow"
        default: return shore.rawValue
        }
    }

    private var sceneLight: Color {
        if isWinter, appearance.kind == .snow, appearance.timeOfDay == .night {
            return Color(red: 0.36, green: 0.44, blue: 0.65)
        }
        return shore.lighting(at: appearance.timeOfDay)
    }

    static func snowfall(kind: WeatherKind, isWinter: Bool, reduceMotion: Bool) -> WeatherParticles? {
        guard isWinter, kind == .snow else { return nil }
        return WeatherParticles(kind: .snow, staticTime: reduceMotion ? 0 : nil, snowCount: 30)
    }

    private func orb(landscape: String, size: CGFloat) -> some View {
        Image(decorative: landscape)
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
            .overlay {
                if appearance.kind == .snow, appearance.timeOfDay == .day {
                    // The collectible snow photographs have a sunset. Refract the overcast
                    // shore through their glass so a daytime snow forecast keeps its own light.
                    Image(decorative: artwork)
                        .resizable().scaledToFill()
                        .scaleEffect(1.13)
                        .frame(width: size, height: size)
                        .mask(RadialGradient(colors: [.white, .clear], center: .center,
                                             startRadius: size * 0.36, endRadius: size * 0.49))
                }
            }
            .clipShape(Circle())
    }

    private func precipitation(lens: CGRect) -> WeatherParticles {
        var particles = Self.snowfall(kind: appearance.kind, isWinter: isWinter, reduceMotion: reduceMotion)
            ?? WeatherParticles(kind: appearance.kind.particle, staticTime: reduceMotion ? 0 : nil, snowCount: 34)
        particles.lens = lens
        particles.wind = wind
        particles.rainIntensity = intensity
        particles.rainOrSnow = rainOrSnow
        return particles
    }

    var body: some View {
        // Keep the complete sphere in wide panoramas even at the largest text size.
        Color.clear.aspectRatio(2.1, contentMode: .fit)
            .frame(minHeight: textSize.isAccessibilitySize ? 133 : 176)
            .overlay { scene }
            .pauseHiddenSky()
    }

    private var scene: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let diameter = min(height * 0.79, width * 0.57)
            let frame = lens(in: proxy.size, diameter: diameter)
            let tint = light.reflection
            ZStack {
                switch appearance.artwork {
                case .glass(let landscape):
                    Image(decorative: artwork)
                        .resizable().scaledToFill()
                        .frame(width: width, height: height)
                        .colorMultiply(sceneLight)
                    let glass = orb(landscape: landscape, size: diameter)
                    glass.scaleEffect(x: 1, y: -0.44)
                        .frame(height: diameter * 0.44)
                        .frame(height: diameter * 0.16, alignment: .top)
                        .clipped()
                        .mask(LinearGradient(colors: [.white.opacity(0.26), .clear], startPoint: .top, endPoint: .bottom))
                        .offset(y: diameter * 0.58)
                    contact(diameter: diameter, tint: tint)
                    glass
                        .overlay(GlassOptics(tint: tint))
                case .panorama(let panorama):
                    Image(decorative: panorama.rawValue)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: width, height: height)
                        .clipped()
                }
                atmosphere
                if appearance.kind.particle != .none {
                    precipitation(lens: frame)
                        .opacity(appearance.kind == .snow ? 0.84 : 0.8)
                }
            }
            .frame(width: width, height: height)
            .clipped()
            .mask(ShoreFade())
        }
    }

    private func lens(in size: CGSize, diameter: CGFloat) -> CGRect {
        let d: CGFloat
        var y = size.height / 2
        switch appearance.artwork {
        case .glass: d = diameter
        case .panorama(let panorama):
            let unit = max(size.height, size.width / 2.13)
            d = unit * (panorama == .snowRiver ? 0.766 : 0.73)
            y -= unit * (panorama == .snowRiver ? 0.02 : 0.06)
        }
        return CGRect(x: (size.width - d) / 2, y: y - d / 2, width: d, height: d)
    }

    private func contact(diameter: CGFloat, tint: Color) -> some View {
        // 接地点は最も暗く、ガラスを通った光だけが少し手前に落ちる。
        Canvas { context, size in
            context.scaleBy(x: size.width, y: size.height)
            let footprint = Path(ellipseIn: CGRect(x: 0, y: 0, width: 1, height: 1))
            let centre = CGPoint(x: 0.5, y: 0.5)
            context.fill(footprint, with: .radialGradient(Gradient(stops: [
                .init(color: .black.opacity(0.86), location: 0),
                .init(color: .black.opacity(0.56), location: 0.32),
                .init(color: .clear, location: 1)
            ]), center: centre, startRadius: 0, endRadius: 0.5))
            context.translateBy(x: 0.43, y: 0.56)
            context.scaleBy(x: 0.34, y: 0.38)
            context.fill(footprint, with: .radialGradient(Gradient(colors: [.white.opacity(0.38), tint.opacity(0.14), .clear]),
                                                         center: centre, startRadius: 0, endRadius: 0.5))
        }
        .frame(width: diameter * 0.72, height: diameter * 0.085)
        .offset(y: diameter * 0.50)
    }

    @ViewBuilder private var atmosphere: some View {
        switch appearance.kind {
        case .fog, .cloudy:
            let fog = appearance.kind == .fog
            EllipticalGradient(colors: [.clear, light.reflection.opacity(fog ? 0.41 : 0.15)],
                               center: .center, startRadiusFraction: 0.30, endRadiusFraction: 0.69)
        case .thunderstorm:
            LinearGradient(colors: [.indigo.opacity(0.25), .clear, .purple.opacity(0.08)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        default:
            if light.blueHour > 0 || light.dawn > 0 {
                LinearGradient(colors: [light.reflection.opacity(0.19), .clear,
                                        Color(red: 1, green: 0.52, blue: 0.48).opacity(0.2), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .opacity(max(light.blueHour, light.dawn))
            }
        }
    }
}

/// Dissolve the sky into the paper above it, ending before the first glass highlight.
private struct ShoreFade: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .white.opacity(0.42), location: 0.04),
            .init(color: .white, location: 0.09)
        ], startPoint: .top, endPoint: .bottom)
    }
}

struct OvernightLow {
    let hour: HourForecast
    let endsThisMorning: Bool

    /// From the first remaining hourly slot in the local 18:00–09:00 window.
    /// Every expected slot must have one valid temperature, including 09:00.
    static func forecast(hours: [HourForecast], now: Date, timeZone: TimeZone) -> Self? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.startOfDay(for: now)
        guard let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day),
              let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day),
              let tomorrowMorning = calendar.date(byAdding: .day, value: 1, to: morning),
              let currentHour = calendar.dateInterval(of: .hour, for: now) else { return nil }
        let endsThisMorning = now <= morning
        let end = endsThisMorning ? morning : tomorrowMorning
        let nextSlot = currentHour.start == now ? now : currentHour.end
        var slot = endsThisMorning ? nextSlot : max(evening, nextSlot)
        let rows = Dictionary(grouping: hours, by: \.date)
        var lowest: HourForecast?
        while slot <= end {
            guard let matches = rows[slot], matches.count == 1, let row = matches.first,
                  UnitSystem.celsius.roundedTemperature(row.temperature) != nil,
                  UnitSystem.fahrenheit.roundedTemperature(row.temperature) != nil else { return nil }
            if lowest.map({ row.temperature < $0.temperature }) ?? true { lowest = row }
            slot = slot.addingTimeInterval(3600)
        }
        guard let lowest else { return nil }
        return Self(hour: lowest, endsThisMorning: endsThisMorning)
    }

    func label(now: Date, timeZone: TimeZone, units: UnitSystem, locale: Locale, stacked: Bool = false) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let temperature = "\(units.roundedTemperature(hour.temperature)!.formatted(.number.locale(locale)))\(units.suffix)"
        let time = hour.date.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).hour())
        let message: String.LocalizationValue
        if endsThisMorning {
            message = stacked ? "今朝9時まで\n最低 \(temperature)\n\(time)ごろ" : "今朝9時まで　最低 \(temperature)（\(time)ごろ）"
        } else if calendar.isDate(hour.date, inSameDayAs: now) {
            message = stacked ? "今夜〜明朝\n最低 \(temperature)\n今夜\(time)ごろ" : "今夜〜明朝　最低 \(temperature)（今夜\(time)ごろ）"
        } else {
            message = stacked ? "今夜〜明朝\n最低 \(temperature)\n明朝\(time)ごろ" : "今夜〜明朝　最低 \(temperature)（明朝\(time)ごろ）"
        }
        return String(localized: message, locale: locale)
    }
}
