import SwiftUI

private enum SkyMotionKey: EnvironmentKey { static let defaultValue = true }
private enum SkyLimitedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var skyMotionAllowed: Bool {
        get { self[SkyMotionKey.self] }
        set { self[SkyMotionKey.self] = newValue }
    }
    var skyMotionLimited: Bool {
        get { self[SkyLimitedKey.self] }
        set { self[SkyLimitedKey.self] = newValue }
    }
}

/// 風景写真に写っている光源とハイライトを残し、球の縁の陰影だけを補う。
/// 表面と光源が動かない間は、反射も同じ位置に留める。
struct GlassOptics: View {
    let tint: Color

    // Schlick approximation for air/glass (n ≈ 1.5). r is the projected
    // distance from the centre divided by the sphere radius.
    static func reflectance(at r: Double) -> Double {
        let cosine = sqrt(max(0, 1 - r * r))
        return 0.04 + 0.96 * pow(1 - min(1, cosine), 5)
    }

    var body: some View {
        // The light reflected at the centre is already in the photograph.
        let rim = Self.samples.map { radius in
            Gradient.Stop(color: tint.opacity((Self.reflectance(at: radius) - 0.04) * 0.24),
                          location: radius)
        }
        return Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            guard radius > 0 else { return }
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let circle = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                                width: 2 * radius, height: 2 * radius))
            // 縁の内側にだけ陰を落とし、中央の水平線は写真の明るさを保つ。
            context.fill(circle, with: .radialGradient(Gradient(stops: [
                .init(color: .clear, location: 0.68),
                .init(color: .black.opacity(0.05), location: 0.84),
                .init(color: .black.opacity(0.18), location: 0.94),
                .init(color: .clear, location: 0.99)
            ]), center: centre, startRadius: 0, endRadius: radius))
            context.fill(circle, with: .radialGradient(Gradient(stops: rim), center: centre,
                                                       startRadius: 0, endRadius: radius))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let samples: [Double] = [0, 0.70, 0.83, 0.91, 0.95, 0.98, 0.994, 1]
}
