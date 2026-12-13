import Foundation

/// Alert and radar timestamps are absolute instants. A local date without
/// an explicit offset must never be interpreted as an official expiry.
enum ProviderDate {
  private static let standard = Date.ISO8601FormatStyle()
  private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

  static func parse(_ value: String?) -> Date? {
    guard let value, !value.isEmpty else { return nil }
    let format = value.contains(".") ? fractional : standard
    guard let match = try? format.consuming(value, startingAt: value.startIndex, in: value.startIndex..<value.endIndex),
          match.upperBound == value.endIndex else { return nil }
    return match.output
  }
}

enum WeatherDateParser {
  static func date(from string: String?, timezone: TimeZone? = nil) -> Date? {
    guard let string, !string.isEmpty else { return nil }
    // Open-Meteo sends date-only and local minute values. Avoid two failed
    // ISO parses per point and keep the UI formatter lock out of ISO parsing.
    let format: String
    switch string.utf8.count {
    case 10: format = "yyyy-MM-dd"
    case 16: format = "yyyy-MM-dd'T'HH:mm"
    default: return ProviderDate.parse(string)
    }
    return WeatherDateFormatterCache.date(
      from: string, format: format, timezone: timezone ?? .gmt
    )
  }
}

extension Array {
  subscript(safe index: Index) -> Element? {
    indices.contains(index) ? self[index] : nil
  }
}
