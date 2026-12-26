import SwiftUI

/// Only the photo area receives precipitation. Particles at three depths share
/// one drawing clock. A fixed phase is also used by static wallpaper exports.
struct WeatherParticles: View {
    let kind: ParticleKind
    var staticTime: TimeInterval?
    var snowCount = 80
    var rainIntensity: WeatherBundle.RainIntensity?
    var rainOrSnow = false
    var wind = 0.0
    var lens: CGRect?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.skyMotionAllowed) private var allowed
    @Environment(\.skyMotionLimited) private var limited
    @Environment(\.scenePhase) private var phase

    static func horizontalDrift(speed: Double, direction: Double) -> Double {
        guard speed.isFinite, speed > 0, direction.isFinite else { return 0 }
        // The wind direction is where the wind comes FROM, in degrees.
        let across = -sin(direction.truncatingRemainder(dividingBy: 360) * .pi / 180)
        return min(speed, 12) / 12 * across
    }

    var body: some View {
        Group {
            if kind == .none {
                EmptyView()
            } else if let staticTime {
                drawing(time: staticTime)
            } else if reduced || !allowed || phase != .active {
                drawing(time: 0)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / (limited ? 20 : 30))) { frame in
                    drawing(time: frame.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Seed {
        let x, y, speed, drift: Double
    }
    private static let seeds: [Seed] = {
        var generator = SeededRandom(seed: 21)
        return (0..<144).map { _ in
            Seed(x: generator.next(), y: generator.next(), speed: generator.next(), drift: generator.next())
        }
    }()

    private var count: Int {
        switch kind {
        case .snow: return snowCount
        case .drizzle: return 28
        case .rain:
            switch rainIntensity {
            case .light: return 38
            case .heavy: return lens == nil ? 110 : 88
            case nil: return lens == nil ? 110 : 65
            }
        case .none: return 0
        }
    }

    private func drawing(time: Double) -> some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let total = min(Self.seeds.count, limited ? count * 2 / 3 : count)
            let drizzle = kind == .drizzle || rainOrSnow
            let light = drizzle || rainIntensity == .light
            let slope = wind * 0.46 + 0.018 * sin(time * 0.73)
            // Batch strokes by depth instead of creating a path and changing
            // graphics state for every drop. Near flakes occasionally cross the lens.
            for layer in 0..<3 {
                // 「雨か雪」では中景だけ雪にし、描画のレイヤー数と粒の総数を増やさない。
                let snow = kind == .snow || (rainOrSnow && layer == 1)
                let depth = Double(layer) / 2
                // ホームの短い風景内で、手前の雨筋が一瞬で通り抜けないようにする。
                let rainSpeed = (light ? 135.0 : 235.0) + depth * (light ? 165.0 : 330.0)
                let velocity = snow ? 15 + depth * 31 : rainSpeed * (lens == nil ? 1 : 0.64)
                let length = (drizzle ? 2.4 : light ? 3.6 : 6.0) * (1 + depth * 1.25)
                let opacity = snow ? 0.34 + depth * 0.45 : (light ? 0.16 : 0.22) + depth * (lens == nil ? 0.21 : 0.12)
                var path = Path()
                for index in stride(from: layer, to: total, by: 3) {
                    let seed = Self.seeds[index]
                    let span = size.height + 32
                    var y = (time * velocity * (0.78 + seed.speed * 0.44) + seed.y * span)
                        .truncatingRemainder(dividingBy: span) - 16
                    var x = seed.x * size.width
                    if snow {
                        x += sin(time * (0.36 + seed.speed * 0.42) + seed.drift * 12) * (4 + depth * 12)
                        x += wind * y * 0.7 + 2.5 * sin(time * 1.1 + seed.x * 9)
                    } else {
                        x += y * slope
                    }
                    x = (x + size.width * 2).truncatingRemainder(dividingBy: size.width)
                    if let lens, layer < 2 {
                        let dx = x - lens.midX, dy = y - lens.midY
                        let r2 = (dx * dx + dy * dy) / (lens.width * lens.width * 0.25)
                        if r2 < 1 {
                            // Slow the apparent fall inside the curved surface without
                            // a jump where the image meets the edge.
                            let factor = 1 + 0.17 * (1 - r2)
                            x = lens.midX + dx * factor
                            y = lens.midY + dy * factor
                        }
                    }
                    if snow {
                        let r = (0.72 + depth * 1.23) * (0.72 + seed.drift * 0.56)
                        path.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                    } else {
                        let trail = length * (0.65 + seed.drift * 0.64)
                        path.move(to: CGPoint(x: x, y: y))
                        path.addLine(to: CGPoint(x: x + slope * trail, y: y + trail))
                    }
                }
                if snow {
                    context.fill(path, with: .color(.white.opacity(opacity)))
                } else {
                    context.stroke(path, with: .color(Color(red: 0.83, green: 0.94, blue: 1).opacity(opacity)),
                                   style: StrokeStyle(lineWidth: 0.45 + depth * 0.55, lineCap: .round))
                }
            }
        }
    }
}
