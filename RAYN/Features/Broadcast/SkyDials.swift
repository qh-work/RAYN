import SwiftUI

/// Sunrise and sunset are endpoints of a time scale. The solid stroke is
/// elapsed daylight. A partial day is never extrapolated into a full path.
struct SolarDial: View {
    let sunrise: Date?
    let sunset: Date?
    let daylight: TimeInterval?
    let now: Date
    let clock: WeatherClock
    var disclosure = false

    var body: some View {
        let interval = DaylightInterval(sunrise: sunrise, sunset: sunset)
        let length = DaylightInterval.label(daylight ?? interval?.duration)
        VStack(spacing: 16) {
            if let interval {
                DaylightArc(progress: interval.progress(at: now),
                            isAboveHorizon: (interval.sunrise...interval.sunset).contains(now))
                    .accessibilityHidden(true)
            } else {
                VStack(spacing: 15) {
                    Image(systemName: "sun.horizon").tvType(72).foregroundStyle(Color.raynGold)
                    Text(daylight == nil ? String(localized: "Astronomical data unavailable") : length)
                        .tvType(36, .medium).singleLine()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 16) {
                DialEvent(symbol: "sunrise", title: String(localized: "Sunrise"), value: clock.time(sunrise))
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    if interval != nil {
                        Text(String(localized: "Daylight") + " " + length).foregroundStyle(.white.opacity(0.78))
                    }
                    if disclosure { DisclosureMark() }
                }
                Spacer(minLength: 0)
                DialEvent(symbol: "sunset", title: String(localized: "Sunset"), value: clock.time(sunset))
            }
            .tvType(25)
            .singleLine(0.68)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DialEvent: View {
    let symbol: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Color.raynGold).accessibilityHidden(true)
            Text(title).foregroundStyle(.white.opacity(0.78))
            Text(value).monospacedDigit().fontWeight(.medium).layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DaylightArc: View {
    let progress: Double
    let isAboveHorizon: Bool

    var body: some View {
        Canvas { context, size in
            let baseline = size.height * 0.9
            let span = size.width * 0.90
            let start = size.width * 0.05
            func point(_ t: Double) -> CGPoint {
                CGPoint(x: start + span * t, y: baseline - sin(t * .pi) * size.height * 0.68)
            }
            func arc(to end: Double) -> Path {
                var path = Path()
                path.move(to: point(0))
                for step in 1...120 { path.addLine(to: point(end * Double(step) / 120)) }
                return path
            }
            func disk(at p: CGPoint, radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius))
            }
            let marker = point(progress)
            let elapsed = arc(to: progress)
            var fill = elapsed
            fill.addLine(to: CGPoint(x: marker.x, y: baseline))
            fill.closeSubpath()
            context.fill(fill, with: .linearGradient(
                Gradient(colors: [Color.raynGold.opacity(0.21), .clear]),
                startPoint: point(0.5), endPoint: CGPoint(x: size.width / 2, y: baseline)
            ))

            var rule = Path()
            rule.move(to: CGPoint(x: 0, y: baseline))
            rule.addLine(to: CGPoint(x: size.width, y: baseline))
            for tick in 0...40 {
                let x = start + span * CGFloat(tick) / 40
                rule.move(to: CGPoint(x: x, y: baseline))
                rule.addLine(to: CGPoint(x: x, y: baseline + (tick.isMultiple(of: 5) ? 13 : 6)))
            }
            context.stroke(rule, with: .color(.white.opacity(0.55)), lineWidth: 1.5)
            context.stroke(arc(to: 1), with: .color(.white.opacity(0.55)),
                           style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [4, 8]))
            context.stroke(elapsed, with: .color(.raynGold), lineWidth: 3)
            context.fill(disk(at: point(0), radius: 4.5), with: .color(.raynGold))
            context.fill(disk(at: point(1), radius: 4.5), with: .color(.white))
            if isAboveHorizon {
                var guide = Path()
                guide.move(to: marker)
                guide.addLine(to: CGPoint(x: marker.x, y: baseline))
                context.stroke(guide, with: .color(.white.opacity(0.6)),
                               style: StrokeStyle(lineWidth: 1.4, dash: [3, 5]))
                let halo = min(86, size.height * 0.32)
                context.fill(disk(at: marker, radius: halo), with: .radialGradient(
                    Gradient(colors: [Color.raynGold.opacity(0.45), .clear]),
                    center: marker, startRadius: 0, endRadius: halo
                ))
                context.fill(disk(at: marker, radius: min(17, size.height * 0.075)), with: .color(Color(hex: 0xFFF6D9)))
            }
        }
    }
}

struct LunarDial: View {
    let moon: MoonPhaseInfo
    let moonrise: Date?
    let moonset: Date?
    let clock: WeatherClock
    var disclosure = false

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 44) {
                MoonDisk(moon: moon, showsCycle: true).frame(maxWidth: 226, maxHeight: 226)
                VStack(alignment: .leading, spacing: 15) {
                    Text(moon.title).tvType(48, .medium).singleLine()
                    HStack(spacing: 18) {
                        Text("Illumination \(Int((moon.illumination * 100).rounded()))%")
                            .tvType(28).foregroundStyle(.white.opacity(0.78))
                        if disclosure { DisclosureMark() }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rule()
            HStack(spacing: 18) {
                Text(String(localized: "Moonrise") + "  " + clock.time(moonrise))
                Spacer(minLength: 0)
                Text("Moon age \(moon.age.formattedNumber(decimals: 1)) days").foregroundStyle(.white.opacity(0.76))
                Spacer(minLength: 0)
                Text(String(localized: "Moonset") + "  " + clock.time(moonset))
            }
            .monospacedDigit()
            .tvType(25)
            .singleLine()
        }
        .accessibilityElement(children: .combine)
    }
}

/// A north-up phase diagram. An unmodified NASA/LRO full-disk image supplies
/// the terrain only. A projected shadow turns with the calculated bright limb.
/// The fine outer arc measures angular phase, independent of percent lit.
struct MoonDisk: View {
    let moon: MoonPhaseInfo
    var showsCycle = false

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let radius = side * (showsCycle ? 0.411 : 0.491)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            context.translateBy(x: center.x, y: center.y)
            if showsCycle { drawCycle(in: &context, radius: side * 0.473) }

            let circle = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
            context.clip(to: circle)
            // The documented LRO image has a black margin. Its visible disk
            // occupies about 84.5% of the width, centered in the source.
            let extent = radius / 0.84
            let texture = context.resolve(Image("MoonSurface"))
            context.draw(texture, in: CGRect(x: -extent, y: -extent, width: 2 * extent, height: 2 * extent))
            context.fill(circle, with: .color(Color(hex: 0xFFE1AD, alpha: 0.10)))
            context.rotate(by: .radians(moon.brightLimbAngle))
            let angle = asin(1 - 2 * moon.illumination)
            let detailed = radius > 44
            let steps = detailed ? 56 : 20
            if detailed {
                // Successive projected contours soften the transition into
                // darkness without a framebuffer blur or a display link.
                for band in 1...13 {
                    let u = Double(band) / 13
                    let terminator = sin(min(.pi / 2, angle + 0.50 * u * u))
                    let opacity = 0.078 * (1 - 0.88 * u) * cos(angle)
                    context.fill(shadow(radius, terminator: terminator, steps: steps),
                                 with: .color(Color(hex: 0x14263C, alpha: opacity)))
                }
            }
            context.fill(shadow(radius, terminator: sin(angle), steps: steps),
                         with: .color(Color(hex: 0x0E1D31, alpha: 0.835)))
            context.fill(circle, with: .radialGradient(
                Gradient(colors: [.clear, Color.black.opacity(0.16)]), center: .zero,
                startRadius: radius * 0.73, endRadius: radius
            ))
            context.stroke(circle, with: .color(.white.opacity(0.21)), lineWidth: 1.4)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func shadow(_ radius: CGFloat, terminator: Double, steps: Int) -> Path {
        var result = Path()
        result.move(to: CGPoint(x: 0, y: radius))
        for step in 1...(2 * steps) {
            let a = Double(step <= steps ? step : 2 * steps - step) * Double.pi / Double(steps)
            let x = sin(a) * (step <= steps ? -1 : terminator)
            result.addLine(to: CGPoint(x: radius * x, y: radius * cos(a)))
        }
        result.closeSubpath()
        return result
    }

    private func drawCycle(in context: inout GraphicsContext, radius: CGFloat) {
        func position(_ fraction: Double, _ r: CGFloat) -> CGPoint {
            let angle = fraction * 2 * Double.pi
            return CGPoint(x: sin(angle) * r, y: -cos(angle) * r)
        }
        var ring = Path()
        for tick in 0..<32 {
            let fraction = Double(tick) / 32
            ring.move(to: position(fraction, radius - (tick.isMultiple(of: 8) ? 7 : 3)))
            ring.addLine(to: position(fraction, radius))
        }
        context.stroke(ring, with: .color(.white.opacity(0.47)), lineWidth: 1.6)
        var arc = Path()
        arc.move(to: position(0, radius))
        for i in 1...128 { arc.addLine(to: position(moon.fraction * Double(i) / 128, radius)) }
        context.stroke(arc, with: .color(.raynGold), lineWidth: 2.2)
        let marker = position(moon.fraction, radius)
        context.fill(Path(ellipseIn: CGRect(x: marker.x - 4.2, y: marker.y - 4.2, width: 8.4, height: 8.4)),
                     with: .color(.raynGold))
    }
}
