import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

enum WeatherTheme: String, Codable, CaseIterable {
    case clearDay
    case clearNight
    case cloudy
    case overcast
    case haze
    case drizzle
    case rain
    case freezingRain
    case showers
    case storm
    case snow
    case hail
    case fog

    var title: String {
        switch self {
        case .clearDay: return String(localized: "Clear Day")
        case .clearNight: return String(localized: "Clear Night")
        case .cloudy: return String(localized: "Cloudy")
        case .overcast: return String(localized: "Overcast")
        case .haze: return String(localized: "Haze / Low Visibility")
        case .drizzle: return String(localized: "Drizzle")
        case .rain: return String(localized: "Rain")
        case .freezingRain: return String(localized: "Freezing Rain")
        case .showers: return String(localized: "Showers")
        case .storm: return String(localized: "Thunderstorm")
        case .snow: return String(localized: "Snow")
        case .hail: return String(localized: "Hail")
        case .fog: return String(localized: "Fog")
        }
    }

    var hasRain: Bool { [.drizzle, .rain, .freezingRain, .showers, .storm].contains(self) }
    var hasSnow: Bool { self == .snow }
    var hasFog: Bool { self == .fog }
    var hasHaze: Bool { self == .haze }
    var hasHail: Bool { self == .hail }

    /// Conservative lower bound when the condition and the measured cloud
    /// percentage describe different levels of the atmosphere.
    var cloudDensity: Double {
        switch self {
        case .clearDay, .clearNight, .haze: return 0
        case .cloudy: return 0.18
        case .overcast: return 0.70
        case .fog: return 0.76
        case .drizzle: return 0.57
        case .freezingRain: return 0.62
        case .showers: return 0.50
        case .rain: return 0.68
        case .snow: return 0.65
        case .storm, .hail: return 0.88
        }
    }

    fileprivate var precipitationWeight: Double {
        switch self {
        case .drizzle: return 0.45
        case .freezingRain, .snow: return 0.72
        case .showers: return 0.85
        case .rain: return 1
        case .storm: return 1.15
        case .hail: return 0.94
        default: return 0
        }
    }

    static func from(
        weatherCode: Int,
        isDay: Bool,
        precipitation: Double,
        windSpeed: Double,
        visibility: Double = 100
    ) -> WeatherTheme {
        if weatherCode == 96 || weatherCode == 99 { return .hail }
        if weatherCode == 95 { return .storm }
        if weatherCode == 56 || weatherCode == 57 || weatherCode == 66 || weatherCode == 67 { return .freezingRain }
        if weatherCode == 51 || weatherCode == 53 || weatherCode == 55 { return .drizzle }
        if weatherCode == 80 || weatherCode == 81 || weatherCode == 82 { return .showers }
        if weatherCode == 71 || weatherCode == 73 || weatherCode == 75 || weatherCode == 77 || weatherCode == 85 || weatherCode == 86 { return .snow }
        if weatherCode >= 61 && weatherCode <= 65 || precipitation > 0.5 { return .rain }
        if weatherCode == 45 || weatherCode == 48 { return .fog }
        if visibility < 5 && weatherCode < 45 { return .haze }
        if weatherCode == 3 { return .overcast }
        if weatherCode == 1 || weatherCode == 2 { return .cloudy }
        return isDay ? .clearDay : .clearNight
    }
}

enum WeatherCodeMapper {
    static func description(for code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? String(localized: "Clear") : String(localized: "Clear Night Sky")
        case 1: return String(localized: "Mostly Clear")
        case 2: return String(localized: "Cloudy")
        case 3: return String(localized: "Overcast")
        case 45, 48: return String(localized: "Fog")
        case 51, 53, 55: return String(localized: "Drizzle")
        case 56, 57: return String(localized: "Freezing Drizzle")
        case 61, 63, 65: return String(localized: "Rain")
        case 66, 67: return String(localized: "Freezing Rain")
        case 71, 73, 75, 77: return String(localized: "Snow")
        case 80, 81, 82: return String(localized: "Showers")
        case 85, 86: return String(localized: "Snow Showers")
        case 95: return String(localized: "Thunderstorm")
        case 96, 99: return String(localized: "Thunderstorm with Hail")
        default: return String(localized: "Changing Weather")
        }
    }

    static func description(for code: Int, isDay: Bool, visibility: Double?) -> String {
        if let visibility, visibility < 5, code < 45 {
            return String(localized: "Haze / Low Visibility")
        }
        return description(for: code, isDay: isDay)
    }

    static func symbol(for code: Int, isDay: Bool, visibility: Double? = nil) -> String {
        if let visibility, visibility < 5, code < 45 { return "cloud.fog.fill" }
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1: return isDay ? "sun.min.fill" : "moon.fill"
        case 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...55: return "cloud.drizzle.fill"
        case 56, 57, 66, 67: return "cloud.sleet.fill"
        case 61...65, 80...82: return "cloud.rain.fill"
        case 71...77, 85...86: return "cloud.snow.fill"
        case 95: return "cloud.bolt.rain.fill"
        case 96, 99: return "cloud.hail.fill"
        default: return "cloud.fill"
        }
    }
}

#if canImport(SwiftUI)
extension Color {
    init(hex: UInt, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}
#endif

/// Solar angles in degrees, visibility in kilometres, cloud cover in percent.
/// The observed weather attenuates direct light much faster than diffuse light.
struct SkyLight: Equatable {
    let theme: WeatherTheme
    let elevation: Double
    let daylight: Double
    let twilight: Double
    let east: Double
    let obscuration: Double
    let mist: Double

    var coolRain: Bool { theme.hasRain || theme.hasHail || theme.hasFog }
    var veilOpacity: Double { mist * 0.63 }
    var cloud: Double { min(1, obscuration * 1.13) }
    var beam: Double { (1 - cloud) * (1 - mist) }
    var halo: Double { Self.smooth((elevation + 4) / 9) * beam }
    var disc: Double { Self.smooth((elevation + 0.82) / 1.5) * beam * Self.smooth((0.7 - obscuration) / 0.29) }

    var starlight: Double {
        Self.smooth((-elevation - 6) / 9) * Self.smooth(1 - obscuration / 0.4) * (1 - mist)
    }

    // The sun follows a short arc beside the central reading. The astronomy
    // page carries the measured angles and event times.
    var sunX: Double { 0.225 + 0.0265 * east }
    var sunY: Double { 0.25 - 0.07 * Self.smooth(elevation / 44) }

    init(elevation: Double, theme: WeatherTheme, cloudCover: Double, azimuth: Double = 180, visibility: Double = 100) {
        self.theme = theme
        let cover = cloudCover.isFinite ? min(1, max(0, cloudCover / 100)) : 0
        let height = elevation.isFinite ? elevation : -12
        let distance = visibility.isFinite ? visibility : 100
        self.elevation = height
        obscuration = max(cover * 0.82, theme.cloudDensity)
        daylight = Self.smooth((height + 10) / 23)
        twilight = Self.smooth(1 - abs(height - 1) / 12) * (1 - obscuration * 0.87)
        east = azimuth.isFinite ? sin(azimuth.truncatingRemainder(dividingBy: 360) * .pi / 180) : 0
        mist = max(theme.hasFog ? 0.86 : (theme.hasHaze ? 0.56 : 0), Self.smooth(1 - distance / 12))
    }

    static func smooth(_ t: Double) -> Double {
        let x = max(0, min(1, t))
        return x * x * (3 - 2 * x)
    }

    /// Shared sRGB ramp with the web client. East-facing twilight is cooler.
    func color(_ night: UInt, _ day: UInt, _ grey: UInt, _ dawn: UInt, _ dusk: UInt) -> UInt {
        func channel(_ shift: Int) -> UInt {
            func value(_ rgb: UInt) -> Double { Double((rgb >> shift) & 255) }
            func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
            let sky = mix(value(night), mix(value(day), value(grey), cloud), daylight)
            let warm = mix(value(dusk), value(dawn), 0.5 + 0.5 * east)
            let vapor = mix(value(0x3C5069), value(theme.hasHaze ? 0xCFBCA6 : 0xBDD1DC), daylight)
            return UInt(mix(mix(sky, warm, twilight), vapor, veilOpacity).rounded())
        }
        return (channel(16) << 16) | (channel(8) << 8) | channel(0)
    }
}

/// Group small weather changes into the same image. Solar movement and
/// temperature updates do not require rebuilding the cloud texture.
struct CloudSheet: Equatable, Sendable {
    static let width = 320, height = 180
    // Everything below the fade is transparent. Skip that part of the field.
    static let rows = (height * 63 + 99) / 100
    let cover: Double
    let mist: Double
    let daylight: Double
    let rain: Bool
    let snow: Bool

    init(_ light: SkyLight) {
        func step(_ x: Double) -> Double { (x * 12).rounded() / 12 }
        cover = step(light.obscuration)
        mist = step(light.mist)
        daylight = step(light.daylight)
        rain = light.coolRain && !light.theme.hasFog
        snow = light.theme.hasSnow
    }
}

/// Only this small optical field and the most recent RGBA bitmap are cached.
/// The work runs off the main actor. No texture generation on the frame clock.
actor CloudRenderer {
    static let shared = CloudRenderer()
    private var last: (sheet: CloudSheet, bytes: [UInt8])?
    private typealias Sample = (density: Float, wisps: Float)

    /// A slanted view through a cloud layer. Projected distances compress
    /// toward the horizon. Rotate successive octaves to avoid a visible grid.
    private static let field: [Sample] = {
        var seed: UInt32 = 0x692D31A9
        let lattice: [Double] = (0..<16384).map { _ in
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            return Double(seed) / 4_294_967_296
        }
        func noise(_ x: Double, _ y: Double) -> Double {
            let i = Int(floor(x)), j = Int(floor(y))
            let a = i & 127, b = (i + 1) & 127, c = (j & 127) << 7, d = ((j + 1) & 127) << 7
            let u = SkyLight.smooth(x - Double(i)), v = SkyLight.smooth(y - Double(j))
            let top = lattice[a + c] + (lattice[b + c] - lattice[a + c]) * u
            let bottom = lattice[a + d] + (lattice[b + d] - lattice[a + d]) * u
            return top + (bottom - top) * v
        }
        func fractal(_ u: Double, _ v: Double, octaves: Int) -> Double {
            var x = u, y = v
            var value = 0.0, amplitude = 0.425
            for _ in 0..<octaves {
                value += amplitude * noise(x, y)
                (x, y) = (1.67 * x + 1.22 * y, 1.67 * y - 1.22 * x)
                amplitude *= 0.59
            }
            return value
        }
        var samples = [Sample]()
        samples.reserveCapacity(CloudSheet.width * CloudSheet.rows)
        for row in 0..<CloudSheet.rows {
            let v = Double(row) / Double(CloudSheet.height)
            let depth = 1 / (1.18 - 0.78 * v)
            for column in 0..<CloudSheet.width {
                let u = Double(column) / Double(CloudSheet.width)
                var x = 5.3 * (u - 0.46) * depth + 5.3
                var y = 10.2 * depth + 12.8
                let warp = noise(x * 1.37, y * 1.37) - 0.5
                x += 0.36 * warp
                y += 0.35 * (noise(y * 1.57, x * 1.57) - 0.5)
                let density = Float(fractal(x, y, octaves: 6))
                // Fine, wind-sheared strands catch the light in clear skies.
                let shear = 48 * v + 12.2 * u + 2.8 * warp + 0.33 * noise(32 * u, 54 * v)
                let haze = fractal(5.25 * u + 11.6, shear, octaves: 5)
                let wisps = SkyLight.smooth((haze - 0.407) * 3.45) * SkyLight.smooth((Double(density) - 0.27) * 2.45)
                samples.append((density, Float(wisps)))
            }
        }
        return samples
    }()

    func pixels(for sheet: CloudSheet) -> [UInt8]? {
        guard !Task.isCancelled else { return nil }
        if let last, last.sheet == sheet { return last.bytes }
        let samples = Self.field
        func tint(_ night: Int, _ day: Int) -> [Double] {
            [16, 8, 0].map { shift in
                let a = Double((night >> shift) & 255), b = Double((day >> shift) & 255)
                return a + (b - a) * sheet.daylight
            }
        }
        let low = tint(0x061522, sheet.snow ? 0x768CA6 : 0x4E667D)
        let high = tint(0x597694, sheet.snow ? 0xD8E5F7 : 0xE3EBF6)
        let cloud = min(1, sheet.cover * 1.22)
        let strength = (1 - 0.52 * sheet.mist) * (0.77 + 0.13 * cloud)
        let overcast = SkyLight.smooth(sheet.cover / 0.30)
        let scattered = (1 - cloud) * (0.71 + 0.29 * sheet.daylight)
        var pixels = [UInt8](repeating: 0, count: 4 * CloudSheet.width * CloudSheet.height)
        for row in 0..<CloudSheet.rows {
            guard !Task.isCancelled else { return nil }
            let v = Double(row) / Double(CloudSheet.height)
            let fade = 1 - SkyLight.smooth((v - 0.25) / 0.38)
            let slope = CloudSheet.width * min(row, 5)
            let distant = CloudSheet.width * min(row, 15)
            for column in 0..<CloudSheet.width {
                let i = row * CloudSheet.width + column
                let n = Double(samples[i].density), edge = Double(samples[i - slope].density)
                let top = Double(samples[i - distant].density)
                let mass = SkyLight.smooth((n - 0.654 + 0.445 * cloud) * 6.8) * overcast
                let scatter = scattered * Double(samples[i].wisps)
                // Compare nearby and deeper samples to shade the undersides.
                let relief = 1.16 * (n - edge) + 0.43 * (n - top)
                let backlit = min(1, max(0, 0.88 - 0.75 * (n - 0.5) + relief - 0.22 * cloud * cloud))
                let value = (0.98 + (backlit - 0.98) * mass) * (sheet.rain ? 0.78 : 1)
                let alpha = fade * (strength * mass + (1 - mass) * 0.25 * scatter)
                for channel in 0..<3 {
                    let color = low[channel] + (high[channel] - low[channel]) * value
                    pixels[i * 4 + channel] = UInt8((alpha * color).rounded())
                }
                pixels[i * 4 + 3] = UInt8((255 * alpha).rounded())
            }
        }
        last = (sheet, pixels)
        return pixels
    }
}

/// An orthographic, north-facing view. Wind is the reported direction
/// it blows *from*, so an easterly wind carries droplets to screen left.
/// Velocities are illustrative, never used to infer weather measurements.
struct PrecipitationField: Equatable {
    let theme: WeatherTheme
    let strength: Double
    let count: Int
    let speed: Double
    let tilt: Double

    static let depths = [0.56, 0.79, 1.03]
    private static let seeds: [Seed] = {
        var state: UInt32 = 0x79BDF0AC
        func sample() -> Double {
            state ^= state << 13
            state ^= state >> 17
            state ^= state << 5
            return Double(state) / 4_294_967_296
        }
        // The sequence and particle order stay stable across redraws and
        // intensity changes. No random generation or allocation per drop.
        return (0..<312).map { _ in
            Seed(x: sample(), y: sample(), scale: 0.82 + 0.36 * sample(),
                 phase: 2 * .pi * sample(), flutter: 0.5 + sample())
        }
    }()

    private struct Seed {
        let x, y, scale, phase, flutter: Double
    }

    struct Mark: Equatable {
        let x, y, length, radius: Double
    }

    /// Integrate the old velocity up to a weather update. Multiplying a
    /// wall clock by a changed wind speed would teleport the whole field.
    struct Travel: Equatable {
        var seconds = 0.0
        var x = 0.0
        var y = 0.0

        func advanced(by interval: TimeInterval, in field: PrecipitationField) -> Self {
            guard interval > 0, interval.isFinite else { return self }
            let fall = interval * field.speed
            return Self(seconds: seconds + interval, x: x + fall * field.tilt, y: y + fall)
        }

        var lightningOpacity: Double {
            let phase = (seconds + 11).truncatingRemainder(dividingBy: 71)
            let beat = phase < 3.2 ? phase : phase - 41
            guard (0..<3.2).contains(beat) else { return 0 }
            return pow(sin(beat * .pi / 3.2), 2) * 0.044
        }
    }

    init(theme: WeatherTheme, windSpeed: Double, windDirection: Double,
         precipitation: Double, intensity: DynamicIntensity) {
        self.theme = theme
        // Providers have different accumulation windows. Use a saturating
        // response to the measured amount, not a fabricated hourly rate.
        let mm = precipitation.isFinite ? max(0, precipitation) : 0
        let base = theme.precipitationWeight
        strength = base == 0 ? 0 : min(1, 0.75 * base + 0.47 * (mm / (mm + 0.8)))
        let budget = Double(intensity.particleCount) * (2.1 + 3.8 * strength)
        let density = (theme.hasSnow || theme.hasHail) ? 0.8 : 1.0
        count = strength == 0 ? 0 : min(Self.seeds.count, Int((budget * density).rounded()))

        let terminal: Double
        let limit: Double
        switch theme {
        case .snow: (speed, terminal, limit) = (58, 1.35, 2.2)
        case .hail: (speed, terminal, limit) = (610, 12, 0.48)
        case .drizzle: (speed, terminal, limit) = (270 + 110 * strength, 3.1, 0.78)
        default: (speed, terminal, limit) = (360 + 190 * strength, 5 + 2.5 * strength, 0.78)
        }
        let wind = windSpeed.isFinite ? max(0, windSpeed) / 3.6 : 0
        let bearing = windDirection.isFinite ? windDirection.truncatingRemainder(dividingBy: 360) : 0
        let crosswind = -sin(bearing * .pi / 180) * wind
        tilt = max(-limit, min(limit, crosswind / terminal))
    }

    func opacity(depth: Double) -> Double {
        theme.hasSnow ? 0.07 + 0.20 * depth : 0.035 + depth * (0.079 + 0.091 * strength)
    }

    func mark(index: Int, travel: Travel, width: Double, height: Double) -> Mark {
        let seed = Self.seeds[index]
        let depth = Self.depths[index % Self.depths.count]
        let factor = seed.scale * depth
        let gust = sin(travel.seconds * 0.77 + depth) * tilt * depth * 21
        let flutter = theme.hasSnow ? sin(travel.seconds * seed.flutter + seed.phase) * 17 * depth : 0
        // Wrap well outside the visible canvas so an angled streak cannot
        // jump while either end is still on screen.
        func wrapped(_ fraction: Double, _ offset: Double, _ extent: Double) -> Double {
            let span = max(0, extent) + 96
            let position = (fraction * span + offset).truncatingRemainder(dividingBy: span)
            return (position < 0 ? position + span : position) - 48
        }
        let x = wrapped(seed.x, travel.x * factor + gust + flutter, width)
        let y = wrapped(seed.y, travel.y * factor, height)
        let pellet = theme.hasSnow || (theme.hasHail && !index.isMultiple(of: 4))
        let radius = pellet ? (theme.hasSnow ? 2.5 : 2) * factor : 0
        let length = pellet ? 0 : speed * factor / (theme == .drizzle ? 18 : 20)
        return Mark(x: x, y: y, length: length, radius: radius)
    }
}
