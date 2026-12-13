import Foundation

struct MoonPhaseInfo: Equatable {
    let title: String
    let illumination: Double
    /// Elapsed solar days since the most recent conjunction.
    let age: Double
    /// Angular cycle fraction. New = 0, first quarter = 0.25, full = 0.5.
    let fraction: Double
    /// Sky-plane rotation from the positive x axis, north up. This is a
    /// geocentric diagram, not a prediction of the view at the local horizon.
    let brightLimbAngle: Double
    let nextPhaseTitle: String
    let nextPhaseDate: Date
}

/// Compact lunar theory for a weather display. The longitude and latitude
/// terms are a truncation of Meeus, Astronomical Algorithms, ch. 47. Major
/// phases are roots of the longitude difference, not fixed age thresholds.
/// Approximate only. Neither rise/set events nor eclipse times are inferred.
enum MoonPhaseCalculator {
    private static let radians = Double.pi / 180
    private static let secondsPerCycle = 29.530588853 * 86_400
    private static let names = [
        String(localized: "New Moon"), String(localized: "Waxing Crescent"),
        String(localized: "First Quarter"), String(localized: "Waxing Gibbous"),
        String(localized: "Full Moon"), String(localized: "Waning Gibbous"),
        String(localized: "Last Quarter"), String(localized: "Waning Crescent")
    ]

    private struct Coordinates {
        let phase: Double
        let latitude: Double
        let sun: Double
        let obliquity: Double
    }

    static func info(at date: Date) -> MoonPhaseInfo {
        let position = coordinates(at: date)
        let f = position.phase / (2 * .pi)
        let quarter = Int(floor(f * 4)) + 1
        let previous = crossing(near: date.addingTimeInterval(-f * secondsPerCycle), target: 0)
        let next = crossing(near: date.addingTimeInterval((Double(quarter) / 4 - f) * secondsPerCycle),
                            target: Double(quarter) * .pi / 2)
        let separation = cos(position.phase) * cos(position.latitude)
        // The Sun is distant, but not at infinity. Account for the small
        // Earth/Moon to Earth/Sun distance ratio when projecting the lit area.
        let phaseCosine = (0.00257 - separation) / sqrt(1.0000066049 - 0.00514 * separation)
        return MoonPhaseInfo(
            title: names[Int((f * 8).rounded()) % 8],
            illumination: min(1, max(0, (1 + phaseCosine) / 2)),
            age: max(0, date.timeIntervalSince(previous) / 86_400),
            fraction: f, brightLimbAngle: limbAngle(position),
            nextPhaseTitle: names[(quarter * 2) % 8], nextPhaseDate: next
        )
    }

    private static func crossing(near estimate: Date, target: Double) -> Date {
        var date = estimate
        for _ in 0..<6 {
            let error = coordinates(at: date).phase - target
            let correction = atan2(sin(error), cos(error)) * secondsPerCycle / (2 * .pi)
            date = date.addingTimeInterval(-correction)
            if abs(correction) < 0.1 { break }
        }
        return date
    }

    private static func coordinates(at date: Date) -> Coordinates {
        // Modern TT − UTC is approximately 69 s. Negligible at display precision.
        let t = (date.timeIntervalSince1970 + 69.184 - 946_728_000) / 3_155_760_000
        let t2 = t * t
        func angle(_ degrees: Double) -> Double { degrees.truncatingRemainder(dividingBy: 360) * radians }
        let l = angle(218.3164477 + 481267.88123421 * t - 0.0015786 * t2)
        let d = angle(297.8501921 + 445267.1114034 * t - 0.0018819 * t2)
        let m = angle(357.5291092 + 35999.0502909 * t - 0.0001536 * t2)
        let p = angle(134.9633964 + 477198.8675055 * t + 0.0087414 * t2)
        let f = angle(93.2720950 + 483202.0175233 * t - 0.0036539 * t2)
        let e = 1 - 0.002516 * t - 0.0000074 * t2
        let sunMean = angle(280.46646 + 36000.76983 * t + 0.0003032 * t2)
        let sunCorrection = (1.914602 - 0.004817 * t) * sin(m)
            + (0.019993 - 0.000101 * t) * sin(2 * m) + 0.000289 * sin(3 * m)
        let sun = sunMean + angle(sunCorrection - 0.00569)
        var delta = 6.288774 * sin(p) + 1.274027 * sin(2 * d - p) + 0.658314 * sin(2 * d)
        delta += 0.213618 * sin(2 * p) - 0.185116 * e * sin(m) - 0.114332 * sin(2 * f)
        delta += 0.058793 * sin(2 * d - 2 * p) + 0.057066 * e * sin(2 * d - m - p)
        delta += 0.053322 * sin(2 * d + p) + 0.045758 * e * sin(2 * d - m)
        delta -= 0.040923 * e * sin(m - p) + 0.034720 * sin(d) + 0.030383 * e * sin(m + p)
        delta += 0.015327 * sin(2 * d - 2 * f) - 0.012528 * sin(p + 2 * f)
        delta += 0.010980 * sin(p - 2 * f) + 0.010675 * sin(4 * d - p) + 0.010034 * sin(3 * p)
        delta += 0.008548 * sin(4 * d - 2 * p) - 0.007888 * e * sin(2 * d + m - p)
        delta -= 0.006766 * e * sin(2 * d + m) + 0.005163 * sin(d - p)
        delta += 0.004987 * e * sin(d + m) + 0.004036 * e * sin(2 * d - m + p)
        delta += 0.003956 * sin(angle(119.75 + 131.849 * t)) + 0.001962 * sin(l - f)
        delta += 0.000318 * sin(angle(53.09 + 479264.29 * t))
        let longitude = l + angle(delta)
        let latitude = angle(5.128122 * sin(f) + 0.280602 * sin(p + f) + 0.277693 * sin(p - f)
                             + 0.173237 * sin(2 * d - f) + 0.055413 * sin(2 * d - p + f))
        let phase = (longitude - sun).truncatingRemainder(dividingBy: 2 * .pi)
        return Coordinates(phase: phase < 0 ? phase + 2 * .pi : phase,
                           latitude: latitude, sun: sun, obliquity: angle(23.439291 - 0.013004 * t))
    }

    private static func limbAngle(_ position: Coordinates) -> Double {
        func equatorial(_ longitude: Double, _ latitude: Double) -> (ra: Double, dec: Double) {
            let epsilon = position.obliquity
            let ra = atan2(sin(longitude) * cos(epsilon) - tan(latitude) * sin(epsilon), cos(longitude))
            let dec = asin(sin(latitude) * cos(epsilon) + cos(latitude) * sin(epsilon) * sin(longitude))
            return (ra, dec)
        }
        let sun = equatorial(position.sun, 0)
        let moon = equatorial(position.sun + position.phase, position.latitude)
        let delta = sun.ra - moon.ra
        let east = cos(sun.dec) * sin(delta)
        let north = sin(sun.dec) * cos(moon.dec) - cos(sun.dec) * sin(moon.dec) * cos(delta)
        return atan2(-north, -east)
    }
}
