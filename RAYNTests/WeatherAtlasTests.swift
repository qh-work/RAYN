import XCTest
#if os(tvOS)
import UIKit
#endif
@testable import RAYN

final class WeatherAtlasTests: XCTestCase {
    private struct Trace: AtlasPath, Equatable {
        var points: [CGPoint] = []
        var moves = 0
        var closures = 0

        mutating func move(to point: CGPoint) {
            moves += 1
            points.append(point)
        }
        mutating func addLine(to point: CGPoint) { points.append(point) }
        mutating func closeSubpath() { closures += 1 }
    }

    private func asset() throws -> Data {
        #if os(tvOS)
        return try XCTUnwrap(NSDataAsset(name: "WeatherAtlas"), "Missing from the app asset catalog").data
        #else
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["RAYN_TEST_ATLAS"])
        return try Data(contentsOf: URL(fileURLWithPath: path))
        #endif
    }

    private func center(_ latitude: Double, _ longitude: Double, _ locale: String = "en") -> AtlasCenter? {
        let city = SavedLocation(name: "Test", administrativeArea: "", country: "",
                                 latitude: latitude, longitude: longitude, timezoneIdentifier: "UTC")
        return AtlasCenter(city, locale: Locale(identifier: locale))
    }

    func testBundledAtlasProjectsShanghaiAndAllMapLayers() throws {
        let atlas = try WeatherAtlas(data: asset())
        let chart = try atlas.chart(for: XCTUnwrap(center(31.23, 121.47)), as: Trace.self)
        for layer in AtlasLayer.allCases {
            let trace = chart[layer]
            XCTAssertGreaterThan(trace.moves, 0, "\(layer)")
            XCTAssertGreaterThan(trace.points.count, trace.moves, "\(layer)")
            XCTAssertTrue(trace.points.allSatisfy { $0.x.isFinite && $0.y.isFinite })
            let polygon = [.land, .lake, .urban].contains(layer)
            XCTAssertEqual(trace.closures, polygon ? trace.moves : 0, "\(layer)")
        }
        let shanghai = try XCTUnwrap(chart.places.first { $0.name == "Shanghai" })
        XCTAssertLessThan(hypot(shanghai.point.x, shanghai.point.y), 5)
        let hangzhou = try XCTUnwrap(chart.places.first { $0.name == "Hangzhou" })
        XCTAssertLessThan(hangzhou.point.x, 0)
        XCTAssertGreaterThan(hangzhou.point.y, 0)
    }

    func testLocalizedNamesUseTheSameCoordinates() throws {
        let atlas = try WeatherAtlas(data: asset())
        let names = ["en": "Suzhou", "zh-Hans": "苏州", "zh-Hant": "蘇州市", "ja": "蘇州市", "ko": "쑤저우시"]
        var point: CGPoint?
        for (locale, name) in names {
            let chart = try atlas.chart(for: XCTUnwrap(center(31.23, 121.47, locale)), as: Trace.self)
            let city = try XCTUnwrap(chart.places.first { $0.name == name }, locale)
            if let point { XCTAssertEqual(point, city.point) }
            point = city.point
        }
    }

    func testBothSidesOfTheDateLineShareAContinuousMap() throws {
        let atlas = try WeatherAtlas(data: asset())
        let east = try atlas.chart(for: XCTUnwrap(center(-16.9, 180)), as: Trace.self)
        let west = try atlas.chart(for: XCTUnwrap(center(-16.9, -180)), as: Trace.self)
        XCTAssertEqual(east.places, west.places)
        for layer in AtlasLayer.allCases { XCTAssertEqual(east[layer], west[layer]) }
        let suva = try XCTUnwrap(east.places.first { $0.name == "Suva" })
        let neiafu = try XCTUnwrap(east.places.first { $0.name == "Neiafu" })
        XCTAssertLessThan(suva.point.x, 0)
        XCTAssertGreaterThan(neiafu.point.x, 0)
    }

    func testPolesAreFiniteAndInvalidLocationsNeverReachTheGrid() throws {
        let atlas = try WeatherAtlas(data: asset())
        for latitude in [-90.0, 90.0] {
            let chart = try atlas.chart(for: XCTUnwrap(center(latitude, -180)), as: Trace.self)
            XCTAssertTrue(chart[.land].points.allSatisfy { $0.x.isFinite && $0.y.isFinite })
            if latitude < 0 {
                XCTAssertTrue(chart[.land].points.contains { $0.y >= WeatherAtlas.width / 2 })
            }
        }
        for invalid in [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude, 181, -181] {
            XCTAssertNil(center(0, invalid))
            XCTAssertNil(center(invalid, 0))
        }
        XCTAssertNil(center(91, 0))
        XCTAssertNil(center(-91, 0))
        XCTAssertNil(AtlasCenter(.currentPlaceholder, locale: .current))
        XCTAssertNotNil(center(0, 0))
    }

    func testInvalidHeaderAndNonMonotonicDirectoryAreRejectedAtLoadTime() throws {
        let data = try asset()
        _ = try WeatherAtlas(data: data)
        XCTAssertThrowsError(try WeatherAtlas(data: Data(data.prefix(12))))
        XCTAssertThrowsError(try WeatherAtlas(data: Data(data.dropLast())))
        var damaged = data
        damaged[0] = 0
        XCTAssertThrowsError(try WeatherAtlas(data: damaged))
        damaged = data
        damaged[12..<16] = Data(repeating: 0, count: 4)
        XCTAssertThrowsError(try WeatherAtlas(data: damaged))
    }

    func testMalformedCellRecordsCannotReadPastTheCell() throws {
        let data = try asset()
        let origin = try XCTUnwrap(center(-88, -178))
        let start = 8 + (90 * 45 + 1) * 4
        guard data.count >= start + 8 else { return XCTFail("Missing first cell") }
        let records: [[UInt8]] = [
            [0],                            // unknown on-disk type
            [1, 128, 128, 128],              // unterminated length
            [1, 3, 1],                      // negative first x
            [8, 0, 17],                     // city outside the cell
            [8, 0, 0, 0, 0, 1, 255],        // name extends into adjacent cell
            [8, 0, 0, 0, 0, 1, 1, 255]      // invalid UTF-8
        ]
        for record in records {
            var damaged = data
            damaged.replaceSubrange(start..<(start + record.count), with: record)
            let atlas = try WeatherAtlas(data: damaged)
            XCTAssertThrowsError(try atlas.chart(for: origin, as: Trace.self), "\(record)")
        }
    }

    func testCancelledProjectionDoesNotBlockTheNextCity() async throws {
        let atlas = try WeatherAtlas(data: asset())
        let first = try XCTUnwrap(center(31.23, 121.47))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try atlas.chart(for: first, as: Trace.self)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled projection returned a map")
        } catch is CancellationError {}
        let second = try atlas.chart(for: XCTUnwrap(center(51.51, -0.13)), as: Trace.self)
        XCTAssertTrue(second.places.contains { $0.name == "London" })
    }
}
