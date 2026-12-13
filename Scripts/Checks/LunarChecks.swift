import Foundation

extension CoreChecks {
    /// Data from the US Naval Observatory, UTC, rounded to one minute.
    /// https://aa.usno.navy.mil/api/moon/phases/year?year=2026
    static func checkLunarEphemeris() throws {
        struct Entry: Decodable {
            let year: Int
            let month: Int
            let day: Int
            let time: String
            let phase: String
        }
        struct File: Decodable { let phasedata: [Entry] }

        let url = URL(fileURLWithPath: "Scripts/Fixtures/usno-phases-2026.json")
        let entries = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).phasedata
        let dates = ISO8601DateFormatter()
        var errors = [TimeInterval]()
        for entry in entries {
            let day = String(format: "%04d-%02d-%02d", entry.year, entry.month, entry.day)
            guard let event = dates.date(from: "\(day)T\(entry.time):00Z") else { throw Failed(message: day) }
            let forecast = MoonPhaseCalculator.info(at: event.addingTimeInterval(-172_800))
            let phase = MoonPhaseCalculator.info(at: event)
            guard phase.title == L10n.string(entry.phase), forecast.nextPhaseTitle == phase.title,
                  phase.brightLimbAngle.isFinite, (0...1).contains(phase.illumination),
                  (0...30).contains(phase.age) else { throw Failed(message: "Unexpected phase on \(day)") }
            errors.append(abs(forecast.nextPhaseDate.timeIntervalSince(event)))
        }
        try expect(errors.count == 50 && (errors.max() ?? .infinity) < 240,
                   "50 USNO 2026 lunar milestones have matching names and <4 min maximum error")
        try expect(errors.reduce(0, +) / Double(errors.count) < 90,
                   "mean absolute lunar milestone error under 90 s in 2026")
    }
}
