import SwiftUI
import UIKit

/// The only weather reading on this offline map is the selected city's.
/// Radar tiles are requested by RadarScene after the viewer opens it.
struct HomeWeatherMap: View {
    let snapshot: WeatherSnapshot
    @Environment(AppState.self) private var appState
    @Environment(\.locale) private var locale
    @Environment(\.raynLayoutScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.legibilityWeight) private var legibility
    @State private var chart: HomeChart?
    @State private var failed: AtlasCenter?

    var body: some View {
        let city = snapshot.location
        let center = AtlasCenter(city, locale: locale)
        let unavailable = center == nil || !snapshot.current.temperature.isFinite || failed == center
        let active = !unavailable && appState.visibleScenes.contains(.radar)
        let temperature = snapshot.current.temperature.degrees(appState.settings.temperatureUnit)
        let title = String(localized: "Weather Map")
        let value = unavailable ? String(localized: "Map unavailable") : city.name + ", " + temperature
        let panel = VStack(spacing: 0) {
            HomeHeading(symbol: "map.fill", title: title, inset: 0).frame(height: 48)
            Group {
                if unavailable {
                    Text("Map unavailable").tvType(25)
                } else if let chart, chart.center == center {
                    let style = AtlasStyle(day: snapshot.current.isDay, scale: scale,
                                           bold: legibility == .bold || contrast == .increased)
                    Canvas(opaque: true, rendersAsynchronously: true) { context, size in
                        style.draw(chart, city: city.name, in: &context, size: size)
                    }
                    .overlay { marker(temperature) }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
        .background(HomePanel())

        Group {
            if active {
                Button { appState.select(scene: .radar) } label: { panel }
                    .buttonStyle(FocusButtonStyle(radius: 24, inset: 0))
                    .accessibilityHint("Press Select to open precipitation radar")
                    .accessibilityIdentifier("weather-map")
            } else {
                panel.accessibilityElement(children: .ignore)
            }
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value))
        .task(id: center) {
            guard let center else { return }
            let result = await HomeMapAtlas.shared.chart(for: center)
            guard !Task.isCancelled else { return }
            failed = result == nil ? center : nil
            chart = result
        }
    }

    private func marker(_ temperature: String) -> some View {
        let day = snapshot.current.isDay
        let ink = day ? Color.white : Color(hex: 0x1A354D)
        return Circle()
            .fill(Color(hex: day ? 0x475E72 : 0xF0F5FA))
            .overlay(Circle().strokeBorder(ink, lineWidth: contrast == .increased ? 4 : 2.5))
            .shadow(color: .black.opacity(0.29), radius: 5, y: 2)
            .overlay {
                Text(verbatim: temperature).tvType(29, .semibold).singleLine(0.55)
                    .foregroundStyle(ink).padding(.horizontal, 6)
            }
            .frame(width: 61 * scale, height: 61 * scale)
    }
}

extension Path: AtlasPath {}
private typealias HomeChart = AtlasChart<Path>

/// Only the public asset is shared. Decoding and path construction run
/// outside the main actor and projected locations live with their views.
private actor HomeMapAtlas {
    static let shared = HomeMapAtlas()
    private lazy var atlas = NSDataAsset(name: "WeatherAtlas").flatMap { try? WeatherAtlas(data: $0.data) }

    func chart(for center: AtlasCenter) -> HomeChart? {
        try? atlas?.chart(for: center, as: Path.self)
    }
}

private struct AtlasStyle {
    let day: Bool
    let scale: CGFloat
    let bold: Bool

    func draw(_ chart: HomeChart, city: String, in canvas: inout GraphicsContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let zoom = max(size.width, size.height) / WeatherAtlas.width
        let water = Color(hex: day ? 0xDAEBFA : 0x112D44)
        canvas.fill(Path(bounds), with: .color(water))
        var map = canvas
        map.translateBy(x: center.x, y: center.y)
        map.scaleBy(x: zoom, y: zoom)
        // Each fill combines all clipped rings, so tile edges have no seams.
        let fill = FillStyle(eoFill: true)
        map.fill(chart[.land], with: .color(Color(hex: day ? 0xF9FAF7 : 0x293D4C)), style: fill)
        map.fill(chart[.urban], with: .color(Color(hex: day ? 0xEDEDEA : 0x3B4B56)), style: fill)
        let roads = Color(hex: day ? 0xEBEAE4 : 0x445966)
        let highways = Color(hex: day ? 0xD9DAD2 : 0x566977)
        map.stroke(chart[.road], with: .color(roads), lineWidth: 1.05)
        map.stroke(chart[.highway], with: .color(highways), lineWidth: 1.55)
        let rivers = Color(hex: day ? 0xB5D5E9 : 0x4D788E)
        map.stroke(chart[.river], with: .color(rivers), lineWidth: 1.3)
        map.stroke(chart[.majorRiver], with: .color(rivers), lineWidth: 1.95)
        map.fill(chart[.lake], with: .color(water), style: fill)
        map.stroke(chart[.coast], with: .color(Color(hex: day ? 0xB7CDD8 : 0x527284)), lineWidth: 1.3)

        let safe = bounds.insetBy(dx: 10, dy: 8)
        let title = city.count > 27 ? city.prefix(26) + "…" : city[...]
        let caption = label(String(title), 23, .semibold, in: canvas, limit: safe.width * 0.82)
        let titleBox = caption.box(at: CGPoint(x: center.x, y: center.y + 51 * scale))
        let credit = label("Natural Earth", 14, .medium, in: canvas)
        let creditBox = credit.box(at: CGPoint(x: safe.maxX - credit.size.width / 2,
                                                y: safe.maxY - credit.size.height / 2))
        var used = [CGRect(x: center.x - 37 * scale, y: center.y - 37 * scale,
                           width: 74 * scale, height: 74 * scale), titleBox, creditBox]
        var names: Set<String> = [city.lowercased()]
        let ink = Color(hex: day ? 0x293A46 : 0xEFF5F8)
        let halo = Color(hex: day ? 0xFBFCFC : 0x1B3141)

        // Try four sides of the surveyed point. The dot never moves to
        // accommodate its label and a clipped name is omitted entirely.
        for place in chart.places {
            if names.count == 9 { break }
            let p = CGPoint(x: center.x + place.point.x * zoom, y: center.y + place.point.y * zoom)
            let dot = CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)
            guard safe.contains(dot), !names.contains(place.name.lowercased()),
                  !used.contains(where: { $0.intersects(dot) }) else { continue }
            let prominent = place.rank < 34
            let text = label(place.name, prominent ? 20 : 18, prominent ? .semibold : .medium, in: canvas)
            let dx = (text.size.width / 2 + 8) * (p.x < center.x ? -1 : 1), dy = text.size.height / 2 + 6
            let options = [CGPoint(x: p.x + dx, y: p.y), CGPoint(x: p.x - dx, y: p.y),
                           CGPoint(x: p.x, y: p.y + dy), CGPoint(x: p.x, y: p.y - dy)]
            for position in options {
                let box = text.box(at: position)
                let occupied = box.union(dot).insetBy(dx: -6, dy: -4)
                guard safe.contains(box), !used.contains(where: { $0.intersects(occupied) }) else { continue }
                names.insert(place.name.lowercased())
                used.append(occupied)
                canvas.fill(Path(ellipseIn: dot.insetBy(dx: -1.2, dy: -1.2)), with: .color(halo))
                canvas.fill(Path(ellipseIn: dot), with: .color(ink))
                text.draw(in: canvas, box: box, ink: ink, halo: halo)
                break
            }
        }
        caption.draw(in: canvas, box: titleBox, ink: ink, halo: halo)
        credit.draw(in: canvas, box: creditBox, ink: ink.opacity(0.84), halo: halo)
    }

    private func label(_ name: String, _ size: CGFloat, _ weight: Font.Weight,
                       in context: GraphicsContext, limit: CGFloat? = nil) -> AtlasLabel {
        func resolve(_ points: CGFloat) -> AtlasLabel {
            let text = context.resolve(Text(verbatim: name).font(.system(size: points, weight: bold ? .bold : weight)))
            return AtlasLabel(text: text, size: text.measure(in: CGSize(width: 2_048, height: 120)))
        }
        let full = resolve(size * scale)
        guard let limit, limit > 0, full.size.width > limit else { return full }
        return resolve(size * scale * limit / full.size.width)
    }
}

private struct AtlasLabel {
    let text: GraphicsContext.ResolvedText
    let size: CGSize

    func box(at point: CGPoint) -> CGRect {
        CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
    }

    func draw(in canvas: GraphicsContext, box: CGRect, ink: Color, halo: Color) {
        var label = text
        label.shading = .color(halo)
        for dx in [-1, 1] {
            for dy in [-1, 1] {
                canvas.draw(label, at: CGPoint(x: box.midX + CGFloat(dx), y: box.midY + CGFloat(dy)))
            }
        }
        label.shading = .color(ink)
        canvas.draw(label, at: CGPoint(x: box.midX, y: box.midY))
    }
}
