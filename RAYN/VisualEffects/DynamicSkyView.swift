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

    static func == (lhs: Self, rhs: Self) -> Bool {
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
            if let texture, texture.sheet == sheet {
                context.draw(context.resolve(texture.image), in: bounds)
            }
            let tint = max(light.twilight, 0.55 * light.mist)
            let shade = 0.62 + 0.38 * max(light.daylight, light.twilight)
            glow(in: context, center: CGPoint(x: size.width * 0.17, y: size.height * 0.26),
                 width: size.width * 0.51, height: size.height * 0.57, stops: [
                    .init(color: Color(hex: 0x041F44, alpha: (0.445 + 0.07 * tint) * shade), location: 0),
                    .init(color: Color(hex: 0x041C3F, alpha: (0.39 + 0.08 * tint) * shade), location: 0.54),
                    .init(color: .clear, location: 1)
                 ])
            context.fill(area, with: .linearGradient(readability, startPoint: .zero, endPoint: bottom))
            if detailMode {
                let opacity = 0.16 + 0.33 * max(light.daylight, light.twilight)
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
            .init(color: Color(hex: light.color(0x081A34, 0x146CBF, 0x54738E, 0x315588, 0x344B79)), location: 0),
            .init(color: Color(hex: light.color(0x18375A, 0x3291D2, 0x839BB0, 0x8EA0B9, 0xB09AA3)), location: 0.34),
            .init(color: Color(hex: light.color(0x295675, 0x7EC6EC, 0xC3D4DD, 0xEEB79B, 0xF2AC79)), location: 0.58),
            .init(color: Color(hex: light.color(0x214567, 0x79BFEB, 0x8CAABD, 0x8B92AD, 0xA5768B)), location: 0.76),
            .init(color: Color(hex: light.color(0x132F51, 0x4A93D3, 0x698AA5, 0x556F97, 0x5B6892)), location: 1)
        ])
    }

    private var readability: Gradient {
        Gradient(stops: [
            .init(color: Color(hex: 0x052145, alpha: 0.57), location: 0),
            .init(color: Color(hex: 0x052145, alpha: 0.52), location: 0.10),
            .init(color: Color(hex: 0x052145, alpha: 0.22), location: 0.16),
            .init(color: .clear, location: 0.22),
            .init(color: .clear, location: 0.36),
            .init(color: Color(hex: 0x072749, alpha: 0.18), location: 0.53),
            .init(color: Color(hex: 0x071D3C, alpha: 0.56), location: 1)
        ])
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
        glow(in: context, center: center, width: 0.68 * unit, height: 0.68 * unit, stops: [
            .init(color: Color(hex: 0xEFF8FF, alpha: 0.38 * strength), location: 0),
            .init(color: .clear, location: 1)
        ])
        glow(in: context, center: center, width: 0.42 * unit, height: 0.42 * unit, stops: [
            .init(color: Color(hex: 0xFFFFFC, alpha: core), location: 0),
            .init(color: Color(hex: 0xFFFFF5, alpha: core), location: 1.82 / 42),
            .init(color: halo.opacity(max(0.89 * light.disc, 0.61 * strength)), location: 2.05 / 42),
            .init(color: halo.opacity(0.58 * strength), location: 3.4 / 42),
            .init(color: halo.opacity(0.26 * strength), location: 6.7 / 42),
            .init(color: Color(hex: 0xFEFBF6, alpha: 0.12 * strength), location: 15.0 / 42),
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
