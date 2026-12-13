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
    @State private var chart: AtlasChart?
    @State private var failed: AtlasCenter?

    var body: some View {
        let city = snapshot.location
        let center = AtlasCenter(city, locale: locale)
        let unavailable = !city.hasValidCoordinates || city.id == SavedLocation.currentPlaceholder.id
            || !snapshot.current.temperature.isFinite || failed == center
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
            guard city.hasValidCoordinates, city.id != SavedLocation.currentPlaceholder.id else { return }
            let result = await WeatherAtlas.shared.chart(for: center)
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

private struct AtlasCenter: Equatable, Sendable {
    let longitude: Double
    let latitude: Double
    let language: Int

    init(_ city: SavedLocation, locale: Locale) {
        longitude = city.longitude
        latitude = city.latitude
        switch locale.language.languageCode?.identifier {
        case "zh": language = locale.language.script?.identifier == "Hant" ? 2 : 1
        case "ja": language = 3
        case "ko": language = 4
        default: language = 0
        }
    }
}

/// Asset lookup, decoding and path construction run outside the main actor.
/// Only the public asset is shared. A projected location lives with its view.
private actor WeatherAtlas {
    static let shared = WeatherAtlas()
    private lazy var data = NSDataAsset(name: "WeatherAtlas")?.data

    func chart(for center: AtlasCenter) -> AtlasChart? {
        guard let data, !Task.isCancelled else { return nil }
        // A sparse coastline or island can have few landmarks at city
        // scale. Widen the view without shifting the temperature marker.
        for span in [5.5, 9.0, 14.0] {
            guard let chart = try? AtlasChart(data: data, center: center, span: span) else { return nil }
            let nearby = chart.places.filter { abs($0.point.y) < 150 && hypot($0.point.x, $0.point.y) > 40 }
            if nearby.count >= 6 || span == 14 { return chart }
        }
        return nil
    }
}

/// RAYNATL1 is generated by Scripts/Atlas/generate.py. Each little-endian
/// directory entry points into one four-degree cell, south to north.
private struct AtlasChart: Sendable {
    struct Place: Sendable {
        let point: CGPoint
        let rank: Int
        let name: String
    }

    let center: AtlasCenter
    var paths = Array(repeating: Path(), count: 8)
    var places: [Place] = []

    init(data: Data, center: AtlasCenter, span: Double = 5.5) throws {
        self.center = center
        let header = 8 + 4051 * 4
        guard data.count >= header, data.starts(with: "RAYNATL1".utf8) else { throw CocoaError(.fileReadCorruptFile) }
        let x = center.longitude + 180, y = center.latitude + 90
        let north = Self.mercator(center.latitude)
        let factor = 550 / span, half = span / 2
        try data.withUnsafeBytes { bytes in
            func offset(_ cell: Int) -> Int {
                Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 8 + 4 * cell, as: UInt32.self)))
            }
            // Wrap cell lookups across the date line, but keep projected
            // longitudes continuous.
            for row in max(0, Int((y - half) / 4))...min(44, Int((y + half) / 4)) {
                for col in Int(floor((x - half) / 4))...Int(floor((x + half) / 4)) {
                    try Task.checkCancellation()
                    let index = row * 90 + (col + 90) % 90
                    let start = offset(index), end = offset(index + 1)
                    guard start >= header, start <= end, end <= bytes.count else { throw CocoaError(.fileReadCorruptFile) }
                    var cell = AtlasReader(bytes: UnsafeRawBufferPointer(rebasing: bytes[start..<end]))
                    let west = Double(col * 4) - x, south = Double(row * 4 - 90)
                    func project(_ dx: Int, _ dy: Int) -> CGPoint {
                        let latitude = south + Double(dy) / 1024
                        let py = (north - Self.mercator(latitude)) * factor
                        // Extend the Antarctic cap to the viewport edge. The
                        // lower limit of the grid is not a coastline.
                        return CGPoint(x: (west + Double(dx) / 1024) * factor,
                                       y: latitude == -90 ? max(py, 275) : py)
                    }
                    let sw = project(0, 0), ne = project(4096, 4096)
                    while cell.remaining > 0 {
                        let kind = try cell.read(UInt8.self)
                        if kind == 8 {
                            let dx = try cell.read(UInt16.self), dy = try cell.read(UInt16.self)
                            guard dx <= 4096, dy <= 4096 else { throw CocoaError(.fileReadCorruptFile) }
                            let point = project(dx, dy)
                            let rank = try cell.read(UInt8.self)
                            let name = try cell.name(language: center.language)
                            if abs(point.x) < 275, abs(point.y) < 275, !name.isEmpty {
                                places.append(Place(point: point, rank: rank, name: name))
                            }
                        } else {
                            guard (1...7).contains(kind) else { throw CocoaError(.fileReadCorruptFile) }
                            let count = try cell.number()
                            guard count >= 2, count <= cell.remaining / 2 else { throw CocoaError(.fileReadCorruptFile) }
                            var dx = 0, dy = 0
                            var first = CGPoint.zero, last = CGPoint.zero
                            for i in 0..<count {
                                dx += try cell.delta()
                                dy += try cell.delta()
                                guard (0...4096).contains(dx), (0...4096).contains(dy) else { throw CocoaError(.fileReadCorruptFile) }
                                let p = project(dx, dy)
                                if i == 0 {
                                    paths[kind].move(to: p)
                                    first = p
                                } else {
                                    paths[kind].addLine(to: p)
                                    if kind == 1 { shore(from: last, to: p, sw: sw, ne: ne) }
                                }
                                last = p
                            }
                            if kind <= 3 { paths[kind].closeSubpath() }
                            if kind == 1 { shore(from: last, to: first, sw: sw, ne: ne) }
                        }
                    }
                }
            }
        }
        places.sort {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return hypot($0.point.x, $0.point.y) < hypot($1.point.x, $1.point.y)
        }
    }

    private mutating func shore(from a: CGPoint, to b: CGPoint, sw: CGPoint, ne: CGPoint) {
        // A segment along the edge of a clipped cell is an artificial seam.
        if a.x == b.x && (a.x == sw.x || a.x == ne.x) { return }
        if a.y == b.y && (a.y == sw.y || a.y == ne.y) { return }
        paths[0].move(to: a)
        paths[0].addLine(to: b)
    }

    private static func mercator(_ latitude: Double) -> Double {
        // Continue at the last local scale near the poles to keep every
        // coordinate finite and the selected location exactly centered.
        let angle = min(85, max(-85, latitude))
        let radians = angle * .pi / 180
        return asinh(tan(radians)) * 180 / .pi + (latitude - angle) / cos(radians)
    }
}

private struct AtlasReader {
    let bytes: UnsafeRawBufferPointer
    var cursor = 0
    var remaining: Int { bytes.count - cursor }

    mutating func read<T: FixedWidthInteger>(_ type: T.Type) throws -> Int {
        guard remaining >= MemoryLayout<T>.size else { throw CocoaError(.fileReadCorruptFile) }
        defer { cursor += MemoryLayout<T>.size }
        return Int(T(littleEndian: bytes.loadUnaligned(fromByteOffset: cursor, as: type)))
    }

    mutating func number() throws -> Int {
        var result = 0
        for shift in [0, 7, 14] {
            let byte = try read(UInt8.self)
            result |= (byte & 127) << shift
            if byte < 128 { return result }
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    mutating func delta() throws -> Int {
        let value = try number()
        return (value >> 1) ^ -(value & 1)
    }

    mutating func name(language: Int) throws -> String {
        let length = try read(UInt8.self)
        guard length <= remaining else { throw CocoaError(.fileReadCorruptFile) }
        defer { cursor += length }
        let names = String(decoding: bytes[cursor..<(cursor + length)], as: UTF8.self)
            .split(separator: "\0", omittingEmptySubsequences: false)
        for index in [language, language == 2 ? 1 : 0, 0] where names.indices.contains(index) && !names[index].isEmpty {
            return String(names[index])
        }
        return ""
    }
}

private struct AtlasStyle {
    let day: Bool
    let scale: CGFloat
    let bold: Bool

    func draw(_ chart: AtlasChart, city: String, in canvas: inout GraphicsContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let zoom = max(size.width, size.height) / 550
        let water = Color(hex: day ? 0xDAEBFA : 0x112D44)
        canvas.fill(Path(bounds), with: .color(water))
        var map = canvas
        map.translateBy(x: center.x, y: center.y)
        map.scaleBy(x: zoom, y: zoom)
        // Each fill combines all clipped rings, so tile edges have no seams.
        let fill = FillStyle(eoFill: true)
        map.fill(chart.paths[1], with: .color(Color(hex: day ? 0xF9FAF7 : 0x293D4C)), style: fill)
        map.fill(chart.paths[2], with: .color(Color(hex: day ? 0xEDEDEA : 0x3B4B56)), style: fill)
        let roads = Color(hex: day ? 0xEBEAE4 : 0x445966)
        let highways = Color(hex: day ? 0xD9DAD2 : 0x566977)
        map.stroke(chart.paths[5], with: .color(roads), lineWidth: 1.05)
        map.stroke(chart.paths[6], with: .color(highways), lineWidth: 1.55)
        let rivers = Color(hex: day ? 0xB5D5E9 : 0x4D788E)
        map.stroke(chart.paths[4], with: .color(rivers), lineWidth: 1.3)
        map.stroke(chart.paths[7], with: .color(rivers), lineWidth: 1.95)
        map.fill(chart.paths[3], with: .color(water), style: fill)
        map.stroke(chart.paths[0], with: .color(Color(hex: day ? 0xB7CDD8 : 0x527284)), lineWidth: 1.3)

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
