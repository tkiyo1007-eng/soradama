import SwiftUI

/// The two sides of twilight have different colours. Keep the forecast glass on
/// the represented instant, even when the viewer is looking at a saved forecast.
struct SkyLight {
    let dawn: Double
    let sunset: Double
    let blueHour: Double
    let daylight: Double
    let weather: WeatherKind
    let isDay: Bool

    init(_ forecast: WeatherBundle, at date: Date? = nil) {
        weather = forecast.kind
        isDay = forecast.isDay
        let instant = date ?? forecast.fetchedAt
        let rise = forecast.sunrise
        let set = forecast.sunset
        var calendar = Calendar(identifier: .gregorian)
        guard let zone = TimeZone(identifier: forecast.timeZoneID),
              [instant, rise, set].allSatisfy({ $0.timeIntervalSinceReferenceDate.isFinite }),
              rise < set else {
            dawn = 0; sunset = 0; blueHour = 0; daylight = isDay ? 1 : 0
            return
        }
        calendar.timeZone = zone
        guard calendar.isDate(rise, inSameDayAs: instant), calendar.isDate(set, inSameDayAs: instant) else {
            dawn = 0; sunset = 0; blueHour = 0; daylight = isDay ? 1 : 0
            return
        }
        let fromRise = instant.timeIntervalSince(rise) / 60
        let fromSet = instant.timeIntervalSince(set) / 60
        // Limit overlapping bands in short winter days.
        let width = min(90, set.timeIntervalSince(rise) / 120)
        dawn = Self.smooth((fromRise + 75) / 75) * Self.smooth(1 - fromRise / width)
        sunset = Self.smooth(1 + fromSet / width) * Self.smooth(1 - fromSet / 55)
        blueHour = Self.smooth((fromSet + 5) / 30) * Self.smooth((85 - fromSet) / 60)
        daylight = Self.smooth((fromRise + 42) / 100) * Self.smooth((50 - fromSet) / 110)
    }

    private static func smooth(_ fraction: Double) -> Double {
        let t = fraction.clamped(to: 0...1)
        return t * t * (3 - 2 * t)
    }

    private var clarity: Double {
        switch weather {
        case .clear: 1
        case .partlyCloudy: 0.82
        case .cloudy, .fog, .snow: 0.43
        default: 0.22
        }
    }

    /// Light reflected from the skyline, shared by the printed sky and the live lens.
    var reflection: Color {
        let cold: Color
        switch weather {
        case .fog, .cloudy: cold = Color(red: 0.82, green: 0.90, blue: 0.97)
        case .drizzle, .rain: cold = Color(red: 0.46, green: 0.83, blue: 0.99)
        case .thunderstorm: cold = Color(red: 0.73, green: 0.65, blue: 1.0)
        case .snow: cold = Color(red: 0.80, green: 0.86, blue: 1)
        default: cold = Color(red: 0.40, green: 0.84, blue: 0.99)
        }
        return cold.blended(with: Color(red: 1, green: 0.82, blue: 0.55), amount: dawn * clarity)
            .blended(with: Color(red: 1, green: 0.60, blue: 0.39), amount: sunset * clarity)
            .blended(with: Color(red: 0.60, green: 0.52, blue: 1), amount: blueHour)
    }

    var controlTint: Color {
        guard isDay else {
            return Color(red: 0.13, green: 0.24, blue: 0.39)
                .blended(with: Color(red: 0.23, green: 0.27, blue: 0.52), amount: blueHour)
        }
        let mist = Color(red: 0.83, green: 0.93, blue: 0.97)
        return mist.blended(with: Color(red: 0.99, green: 0.91, blue: 0.75), amount: dawn * clarity)
            .blended(with: Color(red: 1, green: 0.82, blue: 0.73), amount: sunset * clarity)
    }

    var paper: [Color] {
        let tint = reflection
        if isDay {
            let ivory = Color(red: 1, green: 0.94, blue: 0.84)
            let apricot = Color(red: 1, green: 0.84, blue: 0.76)
            let pearl = Color(red: 0.97, green: 0.99, blue: 1)
            return [pearl.blended(with: tint, amount: 0.15),
                    pearl.blended(with: ivory, amount: dawn).blended(with: apricot, amount: sunset),
                    pearl.blended(with: tint, amount: 0.31)]
        }
        return [Color(red: 0.071, green: 0.132, blue: 0.25),
                Color(red: 0.09, green: 0.17, blue: 0.29)
                    .blended(with: Color(red: 0.19, green: 0.20, blue: 0.44), amount: blueHour),
                Color(red: 0.12, green: 0.20, blue: 0.34).blended(with: tint, amount: 0.13)]
    }

    func backdrop(winter: Bool) -> [Color] {
        let day = weather.skyColors(isDay: true)
        let night = weather.skyColors(isDay: false)
        let frost = Color(red: 0.68, green: 0.87, blue: 0.98)
        let dawnTones = [Color(red: 0.22, green: 0.42, blue: 0.64),
                         Color(red: 0.80, green: 0.87, blue: 0.94), Color(red: 1, green: 0.84, blue: 0.64)]
        let duskTones = [Color(red: 0.18, green: 0.18, blue: 0.43),
                         Color(red: 0.75, green: 0.46, blue: 0.57), Color(red: 1, green: 0.68, blue: 0.44)]
        let blueTones = [Color(red: 0.066, green: 0.10, blue: 0.29),
                         Color(red: 0.23, green: 0.30, blue: 0.66), Color(red: 0.68, green: 0.55, blue: 0.80)]
        return zip(night, day).prefix(3).enumerated().map { i, tones in
            let air = tones.0.blended(with: tones.1, amount: daylight)
                .blended(with: frost, amount: winter ? 0.05 + Double(i) * 0.08 * daylight : 0)
            return air.blended(with: dawnTones[i], amount: dawn * clarity)
                .blended(with: duskTones[i], amount: sunset * clarity)
                .blended(with: blueTones[i], amount: blueHour * clarity)
        }
    }
}

/// Only decorative drawing uses this budget. Forecast updates and controls remain independent.
struct SkyMotionBudget: Equatable {
    let isPaused: Bool
    let limited: Bool

    init(lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
         thermal: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState,
         processors: Int = ProcessInfo.processInfo.activeProcessorCount) {
        isPaused = lowPower || thermal == .serious || thermal == .critical
        limited = thermal == .fair || processors <= 4
    }
}

/// An off-screen stage does not need a display clock. Reading a Bool instead of
/// the scroll offset avoids invalidating the whole forecast on each scroll tick.
private struct VisibleSky: ViewModifier {
    @Environment(\.skyMotionAllowed) private var allowed
    @State private var visible = false

    func body(content: Content) -> some View {
        content.environment(\.skyMotionAllowed, allowed && visible)
            .onGeometryChange(for: Bool.self) { proxy in
                guard let viewport = proxy.bounds(of: .scrollView(axis: .vertical)) else { return true }
                return viewport.intersects(CGRect(origin: .zero, size: proxy.size))
            } action: { visible = $0 }
    }
}

extension View {
    func pauseHiddenSky() -> some View { modifier(VisibleSky()) }
}

struct SkyPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.81 : 1)
            .scaleEffect(!reduced && configuration.isPressed ? 0.982 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}
