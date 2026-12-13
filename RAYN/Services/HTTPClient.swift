import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Minimal transport boundary shared by network-backed providers.
///
/// Providers own URL construction and payload mapping; this client owns only
/// transport and HTTP status validation. Tests and downstream distributions can
/// inject a deterministic client without touching provider or view code.
protocol HTTPClient: Sendable {
  func data(for request: URLRequest) async throws -> Data
}

struct URLSessionHTTPClient: HTTPClient {
  private let session: URLSession

  // Forecast coordinates and search terms appear in request URLs. Share
  // connections across providers without storing those URLs on disk.
  private static let weatherSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    return URLSession(configuration: configuration)
  }()

  init(session: URLSession? = nil) {
    self.session = session ?? Self.weatherSession
  }

  func data(for request: URLRequest) async throws -> Data {
    try Task.checkCancellation()
    let (data, response) = try await session.data(for: request)
    try Task.checkCancellation()
    guard let httpResponse = response as? HTTPURLResponse,
      (200..<300).contains(httpResponse.statusCode)
    else {
      throw WeatherProviderError.invalidResponse
    }
    return data
  }
}
