// Only compiled by the host checks. tvOS continues to use its own String
// Catalogs, CryptoKit, SwiftUI colors and Instruments signposts.
import COpenSSL
import Foundation

extension String {
    init(localized value: String) { self = value }
}

enum SHA256 {
    static func hash(data: Data) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: Int(SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { source in
            _ = COpenSSL.SHA256(source.bindMemory(to: UInt8.self).baseAddress, data.count, &bytes)
        }
        return bytes
    }
}

enum RAYNPerformance {
    struct Interval {}
    static func beginRefresh(force: Bool) -> Interval { Interval() }
    static func endRefresh(_ interval: Interval) {}
}
