import SwiftUI
import CoreGraphics
import Foundation

/// A minute-resolution daylight layer and one independent precipitation
/// surface. Clear, overcast, fog and haze need no display-linked updates.
struct DynamicSkyView: View, Equatable {
    var location: SavedLocation?
    var theme: WeatherTheme = .clearNight
    var cloudCover: Double = 0
    var windSpeed: Double = 0
    var windDirection: Double = 0
    var precipitation: Double = 0
    var visibility: Double = 100
    var intensity: DynamicIntensity = .low
    var reduceMotion = false
    var lightningEnabled = false
    var detailMode = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDimFlashingLights) private var dimFlashes

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.location == rhs.location && lhs.theme == rhs.theme &&
        lhs.cloudCover == rhs.cloudCover && lhs.windSpeed == rhs.windSpeed &&
        lhs.windDirection == rhs.windDirection && lhs.precipitation == rhs.precipitation &&
        lhs.visibility == rhs.visibility && lhs.intensity == rhs.intensity &&
        lhs.reduceMotion == rhs.reduceMotion && lhs.lightningEnabled == rhs.lightningEnabled &&
        lhs.detailMode == rhs.detailMode
    }

    var body: some View {
        let active = phase == .active
        let field = PrecipitationField(theme: theme, windSpeed: windSpeed, windDirection: windDirection,
                                       precipitation: precipitation, intensity: intensity)
        ZStack {
            if active, location != nil {
                TimelineView(.everyMinute) { time in sky(at: time.date) }
            } else {
                sky(at: .now)
            }
            if !reduceTransparency && field.count > 0 {
                PrecipitationLayer(field: field, moving: active && !reduceMotion && !systemReduceMotion,
                                   lightning: lightningEnabled && !dimFlashes && theme == .storm)
                    .opacity(detailMode ? 0.42 : 1)
            }
            if contrast == .increased || reduceTransparency { Color.black.opacity(0.32) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func sky(at date: Date) -> SkyWash {
        let sun = location.map { SolarPositionCalculator.solarPosition(at: date, location: $0) }
        return SkyWash(light: SkyLight(elevation: sun?.elevation ?? -12, theme: theme, cloudCover: cloudCover,
                                       azimuth: sun?.azimuth ?? 180, visibility: visibility),
                       detailMode: detailMode, drawClouds: phase == .active && !reduceTransparency)
    }
}

/// One stationary opaque surface. The larger shapes are drawn at display
/// resolution, only the diffuse cloud texture needs a small pixel buffer.
private struct SkyWash: View {
    let light: SkyLight
    let detailMode: Bool
    let drawClouds: Bool
    @State private var texture: (sheet: CloudSheet, image: Image)?

    var body: some View {
        let sheet = drawClouds ? CloudSheet(light) : nil
        Canvas(opaque: true) { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let bounds = CGRect(origin: .zero, size: size)
            let area = Path(bounds)
            let bottom = CGPoint(x: 0, y: size.height)
            context.fill(area, with: .linearGradient(skyGradient, startPoint: .zero, endPoint: bottom))
            drawSolarLight(in: context, size: size)
            drawStars(in: context, size: size)
            if let texture, texture.sheet == sheet {
                context.draw(context.resolve(texture.image), in: bounds)
            }
            // Match the centre readout without dimming the clouds on either side.
            let tint = max(light.twilight, 0.65 * light.mist, light.cloud)
            let shade = 0.55 + 0.45 * max(light.daylight, light.twilight)
            glow(in: context, center: CGPoint(x: size.width * 0.5, y: size.height * 0.19),
                 width: size.height * (0.43 + 0.14 * tint), height: size.height * 0.52, stops: [
                    .init(color: Color(hex: 0x031E3F, alpha: (0.49 + 0.15 * tint) * shade), location: 0),
                    .init(color: Color(hex: 0x04244B, alpha: (0.47 + 0.17 * tint) * shade), location: 0.39),
                    .init(color: .clear, location: 1)
                 ])
            context.fill(area, with: .linearGradient(readability, startPoint: .zero, endPoint: bottom))
            if detailMode {
                let opacity = 0.28 + 0.34 * max(light.daylight, light.twilight)
                context.fill(area, with: .color(Color(hex: 0x041428, alpha: opacity)))
            }
        }
        .task(id: sheet) {
            guard let sheet else { texture = nil; return }
            guard let bytes = await CloudRenderer.shared.pixels(for: sheet), !Task.isCancelled,
                  let provider = CGDataProvider(data: Data(bytes) as CFData),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let cgImage = CGImage(
                      width: CloudSheet.width, height: CloudSheet.height, bitsPerComponent: 8, bitsPerPixel: 32,
                      bytesPerRow: CloudSheet.width * 4, space: space,
                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
                  ) else { return }
            texture = (sheet, Image(decorative: cgImage, scale: 1))
        }
    }

    private var skyGradient: Gradient {
        Gradient(stops: [
            .init(color: Color(hex: light.color(0x010E26, 0x0A4F9D, 0x44586F, 0x385B91, 0x334E77)), location: 0),
            .init(color: Color(hex: light.color(0x0F2C4F, 0x267FD0, 0x6F869D, 0x909DB8, 0xB399A5)), location: 0.27),
            .init(color: Color(hex: light.color(0x1A3C60, 0x58A6EA, 0xA2B5C7, 0xEAB28E, 0xE8A57A)), location: 0.53),
            .init(color: Color(hex: light.color(0x172E50, 0x6BACDF, 0x8CAABC, 0x9C9DB7, 0xA27692)), location: 0.76),
            .init(color: Color(hex: light.color(0x122749, 0x558CC9, 0x6788A3, 0x567097, 0x596C90)), location: 1)
        ])
    }

    private var readability: Gradient {
        Gradient(stops: [
            .init(color: Color(hex: 0x061732, alpha: 0.615), location: 0),
            .init(color: Color(hex: 0x051732, alpha: 0.585), location: 0.105),
            .init(color: Color(hex: 0x051732, alpha: 0.045), location: 0.16),
            .init(color: .clear, location: 0.18),
            .init(color: .clear, location: 0.35),
            .init(color: Color(hex: 0x062240, alpha: 0.14), location: 0.61),
            .init(color: Color(hex: 0x061836, alpha: 0.53 + 0.13 * light.mist), location: 1)
        ])
    }

    // Stationary points in the quiet margins, kept off the text and controls.
    private static let stars: [(CGFloat, CGFloat, CGFloat)] = [
        (172, 196, 1.1), (231, 303, 0.85), (276, 112, 1.45), (303, 184, 0.75), (348, 317, 1.15),
        (391, 61, 0.95), (418, 226, 1.35), (433, 254, 0.9), (469, 242, 0.85), (509, 171, 1.05),
        (567, 279, 0.85), (606, 133, 1.4), (657, 96, 0.8), (682, 188, 1.1), (749, 322, 0.75),
        (1219, 163, 1.05), (1284, 75, 0.8), (1290, 263, 1.25), (1344, 185, 0.8), (1392, 314, 1),
        (1435, 59, 1.15), (1458, 203, 1.55), (1507, 177, 0.85), (1566, 263, 1.2), (1619, 153, 1),
        (1683, 224, 1.3), (1698, 327, 0.8), (1773, 151, 1), (1844, 264, 0.85)
    ]

    private func drawStars(in context: GraphicsContext, size: CGSize) {
        guard drawClouds, !detailMode, light.starlight > 0.04 else { return }
        var layer = context
        layer.scaleBy(x: size.width / 1920, y: size.height / 1080)
        var path = Path()
        for (x, y, r) in Self.stars {
            path.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        }
        layer.fill(path, with: .color(Color(hex: 0xEAF4FF, alpha: 0.67 * light.starlight)))
    }

    private func drawSolarLight(in context: GraphicsContext, size: CGSize) {
        let x = size.width * light.sunX
        if light.twilight > 0.01 {
            glow(in: context, center: CGPoint(x: x, y: size.height * 0.39),
                 width: size.width * 0.69, height: size.height * 0.38, stops: [
                    .init(color: Color(hex: 0xFFD198, alpha: 0.87 * light.twilight), location: 0),
                    .init(color: Color(hex: 0xFF9973, alpha: 0.40 * light.twilight), location: 0.49),
                    .init(color: .clear, location: 1)
                 ])
        }
        guard !detailMode, light.beam > 0.06, light.elevation > -4 else { return }
        let center = CGPoint(x: x, y: size.height * light.sunY)
        let unit = min(size.width, size.height)
        let strength = light.halo
        let core = max(light.disc, 0.62 * strength)
        let t = SkyLight.smooth(light.elevation / 14)
        let halo = Color(.sRGB, red: 1, green: (203 + 48 * t) / 255, blue: (136 + 106 * t) / 255)
        glow(in: context, center: center, width: 0.50 * unit, height: 0.50 * unit, stops: [
            .init(color: Color(hex: 0xFFF1E2, alpha: 0.58 * strength), location: 0),
            .init(color: Color(hex: 0xDFF3FF, alpha: 0.29 * strength), location: 16.0 / 50),
            .init(color: .clear, location: 1)
        ])
        glow(in: context, center: center, width: 0.20 * unit, height: 0.20 * unit, stops: [
            .init(color: Color(hex: 0xFFFFFC, alpha: core), location: 0),
            .init(color: Color(hex: 0xFFFFF7, alpha: core), location: 1.65 / 20),
            .init(color: halo.opacity(max(0.95 * light.disc, 0.66 * strength)), location: 1.97 / 20),
            .init(color: halo.opacity(0.81 * strength), location: 2.36 / 20),
            .init(color: halo.opacity(0.58 * strength), location: 3.8 / 20),
            .init(color: halo.opacity(0.29 * strength), location: 7.4 / 20),
            .init(color: Color(hex: 0xFFFBF1, alpha: 0.06 * strength), location: 13.0 / 20),
            .init(color: .clear, location: 1)
        ])
    }

    private func glow(in context: GraphicsContext, center: CGPoint, width: CGFloat, height: CGFloat,
                      stops: [Gradient.Stop]) {
        var layer = context
        layer.translateBy(x: center.x, y: center.y)
        layer.scaleBy(x: width, y: height)
        let square = Path(CGRect(x: -1, y: -1, width: 2, height: 2))
        layer.fill(square, with: .radialGradient(Gradient(stops: stops), center: .zero,
                                                 startRadius: 0, endRadius: 1))
    }
}

private struct PrecipitationLayer: View {
    let field: PrecipitationField
    let moving: Bool
    let lightning: Bool
    @Environment(\.displayScale) private var displayScale
    @State private var travel = PrecipitationField.Travel()
    @State private var anchor = ContinuousClock.now

    private func elapsed(until now: ContinuousClock.Instant) -> TimeInterval {
        let delta = anchor.duration(to: now).components
        return Double(delta.seconds) + Double(delta.attoseconds) / 1e18
    }

    private struct Motion: Equatable {
        let field: PrecipitationField
        let moving: Bool
    }

    var body: some View {
        GeometryReader { geometry in
            // Cap the animated surface at 1536 px wide even on a 4K TV.
            // Text, plots and static gradients retain native resolution.
            let pixelWidth = geometry.size.width * displayScale
            let scale = min(1, 1536 / max(1, pixelWidth))
            Group {
                if moving {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { _ in
                        surface(travel.advanced(by: elapsed(until: .now), in: field))
                    }
                } else {
                    surface(travel)
                }
            }
            .frame(width: geometry.size.width * scale, height: geometry.size.height * scale)
            .scaleEffect(1 / scale, anchor: .topLeading)
        }
        .clipped()
        .onChange(of: Motion(field: field, moving: moving)) { previous, _ in
            let now = ContinuousClock.now
            if previous.moving {
                travel = travel.advanced(by: elapsed(until: now), in: previous.field)
            }
            anchor = now
        }
    }

    private func surface(_ position: PrecipitationField.Travel) -> some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let width = 1920.0
            let height = width * size.height / size.width
            context.scaleBy(x: size.width / width, y: size.width / width)
            let snow = field.theme.hasSnow
            let ice = field.theme.hasHail || field.theme == .freezingRain
            let tint = Color(hex: snow ? 0xEDF7FF : (ice ? 0xC6E8FF : 0xC3E0F3))

            // A batched path for each depth plane. Vertical shading eases
            // the effect out at the navigation row and status line.
            let depths = PrecipitationField.depths
            for (plane, depth) in depths.enumerated() {
                var path = Path()
                for i in stride(from: plane, to: field.count, by: depths.count) {
                    let drop = field.mark(index: i, travel: position, width: width, height: height)
                    if drop.radius > 0 {
                        path.addEllipse(in: CGRect(x: drop.x - drop.radius, y: drop.y - drop.radius,
                                                   width: 2 * drop.radius, height: 2 * drop.radius))
                    } else {
                        let tail = CGPoint(x: drop.x - field.tilt * drop.length, y: drop.y - drop.length)
                        path.move(to: tail)
                        path.addLine(to: CGPoint(x: drop.x, y: drop.y))
                    }
                }
                let alpha = field.opacity(depth: depth)
                let gradient = Gradient(stops: [
                    .init(color: tint.opacity(alpha * 0.40), location: 0),
                    .init(color: tint.opacity(alpha * 0.94), location: 0.19),
                    .init(color: tint.opacity(alpha), location: 0.48),
                    .init(color: tint.opacity(alpha * 0.66), location: 0.65),
                    .init(color: tint.opacity(alpha * 0.24), location: 0.82),
                    .init(color: tint.opacity(alpha * 0.12), location: 1)
                ])
                let ink = GraphicsContext.Shading.linearGradient(
                    gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: height)
                )
                if snow || field.theme.hasHail { context.fill(path, with: ink) }
                if !snow {
                    let weight = (field.theme == .drizzle ? 0.67 : 0.9) + 1.08 * depth
                    context.stroke(path, with: ink, style: StrokeStyle(lineWidth: weight, lineCap: .round))
                }
            }
            if moving && lightning && position.lightningOpacity > 0 {
                let center = CGPoint(x: width * 0.79, y: 0)
                let glow = Color(hex: 0xCBDDFF, alpha: position.lightningOpacity)
                let area = Path(CGRect(x: 0, y: 0, width: width, height: height * 0.61))
                context.fill(area, with: .radialGradient(Gradient(colors: [glow, .clear]),
                             center: center, startRadius: 0, endRadius: height * 0.61))
            }
        }
    }
}
