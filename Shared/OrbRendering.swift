import SwiftUI

// MARK: - 空玉の描画

/// その日の天気が閉じ込められたガラス玉。
/// 天気の種類×気温×日付シードから、同じ日は常に同じ、日が違えば少し違う模様になる。
struct OrbView: View {
    let orb: DailyOrb
    var size: CGFloat = 44
    /// クリスタル玉の明滅アニメーションを止めて静止画として描く。
    /// `ImageRenderer`(壁紙・共有カード)とウィジェットは `TimelineView` の中身を
    /// 描画しないため、その文脈では必ず false にすること。
    var animated: Bool = true
    /// 記録した季節の光や雲を重ねるか。
    /// 空玉ずかんの「天気」のマスは季節に依存しない見本なので false にする。
    var showsSeason: Bool = true
    /// 任意の季節背景。風景の光に重ね、月の手前には置かない。
    var backgroundArtwork: String? = nil

    /// 玉の中の空の色。時間帯によって朝焼け・夕暮れ・夜空に変わる。
    private var baseColors: [Color] {
        switch orb.timeOfDay {
        case .dawn:
            // 朝焼け: 藍から桃色へ抜ける
            return [Color(red: 0.36, green: 0.44, blue: 0.78),
                    Color(red: 0.98, green: 0.66, blue: 0.62),
                    Color(red: 1.0, green: 0.85, blue: 0.68)]
        case .dusk:
            // 夕暮れ: 紫から橙へ落ちる
            return [Color(red: 0.09, green: 0.16, blue: 0.38),
                    Color(red: 0.39, green: 0.38, blue: 0.59),
                    Color(red: 0.88, green: 0.49, blue: 0.46),
                    Color(red: 1.0, green: 0.67, blue: 0.33)]
        case .night:
            return orb.kind.skyColors(isDay: false)
        case .day:
            return orb.kind.skyColors(isDay: true)
        }
    }

    /// 気温による色味(暑い日は暖色、寒い日は氷色のにじみ)
    private var temperatureTint: Color? {
        if orb.tempMax >= 30 { return Color(red: 1.0, green: 0.55, blue: 0.30) }
        if orb.tempMax >= 25 { return Color(red: 1.0, green: 0.80, blue: 0.45) }
        if orb.tempMax < 5 { return Color(red: 0.60, green: 0.85, blue: 1.0) }
        return nil
    }

    /// 季節ごとの空気感。同じ晴れでも春は霞み、秋は澄む。
    private var seasonTint: (color: Color, opacity: Double)? {
        switch orb.season {
        case .spring: return (Color(red: 1.0, green: 0.85, blue: 0.90), 0.30) // 霞んだ桃色
        case .summer: return (Color(red: 1.0, green: 0.95, blue: 0.70), 0.22) // 強い陽射し
        case .autumn: return (Color(red: 0.45, green: 0.55, blue: 0.95), 0.20) // 高く澄んだ青
        case .winter: return (Color(red: 0.80, green: 0.92, blue: 1.0), 0.26)  // 冴えた冷気
        }
    }

    var body: some View {
        OrbGlassSurface(isQuartz: orb.isMilestone, size: size, animated: animated) {
            sky
        }
        .overlay {
            if size >= 80 && !orb.isMilestone {
                GlassOptics(tint: baseColors.last ?? .cyan)
            }
        }
        .accessibilityLabel(Text(orb.isMilestone
            ? String(localized: "\(orb.dateKey)の特別な空玉クリスタル、\(orb.season.label)の\(orb.timeOfDay.label)、\(orb.kind.label)")
            : String(localized: "\(orb.dateKey)の空玉、\(orb.season.label)の\(orb.timeOfDay.label)、\(orb.kind.label)")))
    }

    var landscapeName: String { orb.landscapeName }

    private var sky: some View {
        // The photograph already includes the refracted horizon and the glass rim.
        ZStack {
            Image(landscapeName)
                .resizable()
                .interpolation(.high)
            if let backgroundArtwork {
                Image(backgroundArtwork).resizable().blendMode(.softLight).opacity(0.12)
            }
            LinearGradient(colors: baseColors, startPoint: .top, endPoint: .bottom)
                .blendMode(.softLight)
                .opacity(orb.timeOfDay == .day || orb.timeOfDay == .night ? 0.16 : 0.45)
            if let tint = temperatureTint {
                LinearGradient(colors: [.clear, tint.opacity(0.13)], startPoint: .center, endPoint: .bottom)
                    .blendMode(.softLight)
            }
            if showsSeason, let season = seasonTint {
                LinearGradient(colors: [season.color.opacity(season.opacity), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .blendMode(.softLight)
            }
            if orb.timeOfDay == .night, let phase = orb.moonPhase, phase != .newMoon,
               let illumination = orb.moonIllumination {
                moonView(phase, illumination: illumination)
            }
        }
        .frame(width: size, height: size)
        .clipped()
    }

    /// その夜の月。満ち欠けを影で表現する。
    /// 満月の夜だけは、まわりに淡い暈(かさ)が広がる特別な見た目になる。
    private func moonView(_ phase: MoonPhase, illumination: Double) -> some View {
        // カレンダーの小さな玉(38pt)でも満ち欠けが分かる大きさにする
        let moonSize = size * (size < 60 ? 0.19 : 0.145)
        // 影の円を横にずらして満ち欠けを作る。ずらした幅がそのまま光る部分の幅になるので、
        // 満ちているほど大きくずらす(illumination をそのまま使う)
        // 相の区分(0.25刻み)ではなく実際の月齢から連続的に決めるので、
        // 同じ「三日月」でも日ごとに少しずつ形が変わる
        let shadowShift = moonSize * illumination

        return ZStack {
            // 満月だけ、まわりに淡い暈(かさ)を広げる
            if phase == .fullMoon {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(red: 1.0, green: 0.98, blue: 0.86).opacity(0.55), .clear],
                            center: .center, startRadius: 0, endRadius: moonSize * 1.6
                        )
                    )
                    .frame(width: moonSize * 3.2, height: moonSize * 3.2)
                    .blendMode(.screen)
            }

            // 月本体。Canvas で「白い円から影の円を引く」ことで満ち欠けを作る。
            // blendMode(.destinationOut) はレイヤーの重なり方に左右されやすいので、
            // 描画を Canvas に閉じ込めて確実に切り抜く。
            Canvas { context, canvasSize in
                let rect = CGRect(origin: .zero, size: canvasSize)
                context.drawLayer { layer in
                    layer.fill(Path(ellipseIn: rect), with: .radialGradient(
                        Gradient(colors: [.white, Color(red: 0.91, green: 0.90, blue: 0.79),
                                          Color(red: 0.68, green: 0.72, blue: 0.77)]),
                        center: CGPoint(x: rect.width * 0.37, y: rect.height * 0.32),
                        startRadius: 0, endRadius: rect.width * 0.78))
                    if phase != .fullMoon {
                        let shifted = rect.offsetBy(
                            dx: (phase.isWaxing ? -1 : 1) * shadowShift,
                            dy: 0
                        )
                        layer.blendMode = .destinationOut
                        layer.fill(Path(ellipseIn: shifted), with: .color(.black))
                    }
                }
            }
            .frame(width: moonSize, height: moonSize)
            .shadow(color: Color(red: 1.0, green: 0.95, blue: 0.8).opacity(0.85), radius: moonSize * 0.45)
        }
        .frame(width: size, height: size)
        // 玉の右上に置く
        .offset(x: size * 0.20, y: -size * 0.20)
    }
}

private struct OrbGlassSurface<Sky: View>: View {
    let isQuartz: Bool
    let size: CGFloat
    let animated: Bool
    @ViewBuilder let sky: () -> Sky
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @Environment(\.skyMotionAllowed) private var motion
    @Environment(\.skyMotionLimited) private var limited

    var body: some View {
        ZStack {
            // Light transmitted through the lower edge falls on the surface beneath the orb.
            Ellipse()
                .fill(RadialGradient(colors: [.white.opacity(0.72), .cyan.opacity(0.16), .clear],
                                     center: .center, startRadius: 0, endRadius: size * 0.21))
                .frame(width: size * 0.49, height: size * 0.026)
                .blur(radius: size * 0.013)
                .offset(y: size * 0.50)
            if !isQuartz {
                sky().clipShape(Circle())
            } else if animated && motion && !limited && phase == .active && !reduceMotion && size >= 80 {
                TimelineView(.animation(minimumInterval: 1 / 12)) { timeline in
                    surface(light: 0.5 + 0.5 * sin(timeline.date.timeIntervalSinceReferenceDate * 1.1))
                }
            } else {
                surface(light: 0.65)
            }
            if size < 80 {
                compactRim
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.34), radius: size * 0.035, y: size * 0.035)
    }

    private var compactRim: some View {
        // At calendar scale, the photographed rim can shrink to less than one pixel.
        // Catch light on two short sections of the actual silhouette.
        let unitRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        let outline = isQuartz ? QuartzCut.outline : Path(ellipseIn: unitRect)
        let width: CGFloat = 0.7
        let transform = CGAffineTransform(translationX: width / 2, y: width / 2)
            .scaledBy(x: size - width, y: size - width)
        return outline.applying(transform)
            .stroke(LinearGradient(stops: [
                .init(color: .white.opacity(0.62), location: 0.15),
                .init(color: .white.opacity(0.30), location: 0.22),
                .init(color: .clear, location: 0.34),
                .init(color: .clear, location: 0.72),
                .init(color: Color(red: 0.78, green: 0.88, blue: 1).opacity(0.38), location: 0.86)
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: width)
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // Optical geometry is in unit coordinates so the calendar uses exactly
    // the same cut and lighting as the larger orb on the weather page.
    private func surface(light: Double) -> some View {
        Canvas { context, canvasSize in
            guard let sky = context.resolveSymbol(id: 0), let reflection = context.resolveSymbol(id: 1) else { return }
            context.scaleBy(x: canvasSize.width, y: canvasSize.height)
            let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
            context.clip(to: QuartzCut.outline)
            // Enlarge the core slightly so the cut crystal has one outer edge.
            context.draw(sky, in: bounds.insetBy(dx: -0.06, dy: -0.06))
            drawFacets(in: context, sky: sky, reflection: reflection, light: light)
        } symbols: {
            sky().frame(width: size, height: size).tag(0)
            Image("OrbQuartzReflection")
                .resizable()
                .saturation(0.66)
                .frame(width: size, height: size)
                .tag(1)
        }
    }

    private func drawFacets(in context: GraphicsContext, sky: GraphicsContext.ResolvedSymbol,
                            reflection: GraphicsContext.ResolvedSymbol, light: Double) {
        let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        var facets = QuartzCut.outline
        facets.addPath(QuartzCut.window)
        var shell = context
        shell.clip(to: facets, style: FillStyle(eoFill: true))
        var refracted = shell
        refracted.translateBy(x: 1, y: 1)
        refracted.scaleBy(x: -1, y: -1)
        refracted.draw(sky, in: bounds)
        shell.blendMode = .hardLight
        shell.opacity = 0.83
        shell.draw(reflection, in: bounds)
        shell.blendMode = .screen
        shell.opacity = 0.27 + 0.13 * light
        shell.draw(reflection, in: bounds)
    }
}

private enum QuartzCut {
    // Points follow the girdle and the table of the selected cut. The clear
    // table is a window onto the weather, even for a previously saved orb.
    static let outline = polygon([
        (0.00, 0.49), (0.015, 0.37), (0.052, 0.265), (0.18, 0.105),
        (0.35, 0.025), (0.52, 0.002), (0.72, 0.054), (0.85, 0.15),
        (0.92, 0.265), (0.977, 0.365), (0.996, 0.49), (0.975, 0.635),
        (0.936, 0.73), (0.84, 0.858), (0.665, 0.961), (0.562, 0.996),
        (0.34, 0.979), (0.205, 0.917), (0.115, 0.833), (0.045, 0.71)
    ])
    static let window = polygon([
        (0.103, 0.399), (0.243, 0.186), (0.607, 0.096), (0.869, 0.339),
        (0.877, 0.697), (0.645, 0.868), (0.409, 0.918), (0.131, 0.696)
    ])

    private static func polygon(_ coordinates: [(CGFloat, CGFloat)]) -> Path {
        var path = Path()
        path.addLines(coordinates.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        return path
    }
}
