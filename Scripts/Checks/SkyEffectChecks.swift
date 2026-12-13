import Foundation

extension CoreChecks {
    static func checkSkyEffects() throws {
        let dawn = SkyLight(elevation: 1, theme: .clearDay, cloudCover: 0, azimuth: 90)
        let dusk = SkyLight(elevation: 1, theme: .clearDay, cloudCover: 0, azimuth: 270)
        let fog = SkyLight(elevation: 1, theme: .fog, cloudCover: 80, visibility: 0.3)
        let morning = dawn.color(0x123456, 0x234567, 0x345678, 0x456789, 0x56789A)
        let evening = dusk.color(0x123456, 0x234567, 0x345678, 0x456789, 0x56789A)
        try expect(morning == 0x456789 && evening == 0x56789A,
                   "solar bearing separates morning and evening colors at identical elevation")
        try expect(fog.veilOpacity > dawn.veilOpacity && fog.twilight < dawn.twilight,
                   "low visibility softens direct light and increases diffuse light")

        func field(_ theme: WeatherTheme, from: Double = 90, speed: Double = 10,
                   amount: Double = 0.2, intensity: DynamicIntensity = .medium) -> PrecipitationField {
            PrecipitationField(theme: theme, windSpeed: speed, windDirection: from,
                               precipitation: amount, intensity: intensity)
        }
        let still: [WeatherTheme] = [.clearDay, .clearNight, .cloudy, .overcast, .haze, .fog]
        try expect(still.allSatisfy { field($0).count == 0 },
                   "dry skies have no display-linked particles")
        let east = field(.rain)
        let west = field(.rain, from: 270)
        try expect(east.tilt < 0 && west.tilt > 0 && field(.rain, from: 0).tilt == 0,
                   "wind bearings describe the source rather than the destination")
        let light = field(.rain, amount: 0.05)
        let heavy = field(.rain, amount: 3)
        try expect(light.count < heavy.count && light.speed < heavy.speed,
                   "reported accumulation influences streak density and speed")
        try expect(field(.rain, intensity: .low).count < east.count && east.count < field(.rain, intensity: .high).count,
                   "three motion settings keep distinct particle budgets")
        let start = PrecipitationField.Travel()
        let travelled = start.advanced(by: 1, in: east)
        let returned = travelled.advanced(by: 1, in: west)
        try expect(travelled.x < 0 && abs(returned.x) < 1e-8 && returned.y == 2 * east.speed,
                   "wind reversal integrates previous travel without resetting depth planes")
        let snow = field(.snow, speed: 0)
        let first = snow.mark(index: 0, travel: start, width: 1920, height: 1080)
        let later = snow.mark(index: 0, travel: start.advanced(by: 1, in: snow), width: 1920, height: 1080)
        try expect(first.radius > 0 && first.length == 0 && first.x != later.x && first.y != later.y,
                   "snow drifts in calm air while descending")
        let hail = field(.hail)
        try expect(hail.mark(index: 0, travel: start, width: 1920, height: 1080).length > 0 &&
                   hail.mark(index: 1, travel: start, width: 1920, height: 1080).radius > 0,
                   "hail combines hard pellets with a sparse rain layer")
        let bounded = WeatherTheme.allCases.allSatisfy { theme in
            let effect = field(theme, from: 271, speed: 260, amount: 90, intensity: .high)
            let position = start.advanced(by: 1_000_000_000, in: effect)
            return effect.count <= 312 && (0..<effect.count).allSatisfy { i in
                let sample = effect.mark(index: i, travel: position, width: 1920, height: 1080)
                return (-48...1968).contains(sample.x) && (-48...1128).contains(sample.y)
                    && sample.length * max(1, abs(effect.tilt)) < 48
                    && sample == effect.mark(index: i, travel: position, width: 1920, height: 1080)
            }
        }
        try expect(bounded, "deterministic paths remain bounded through long sessions and high wind")
        let flashLevels = (0...710).map { PrecipitationField.Travel(seconds: Double($0) / 10).lightningOpacity }
        try expect((flashLevels.max() ?? 1) <= 0.044 && flashLevels.filter { $0 > 0 }.count < 70,
                   "optional storm lighting stays below 4.5 percent and is absent most of the time")
    }
}
