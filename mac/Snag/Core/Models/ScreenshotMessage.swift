import Foundation

/// The screen of an app, or in a request the hash of the picture Snag already has.
struct ScreenshotMessage: Codable, Equatable {
    /// “taken”, “unchanged”, “inactive”, “secure” or “unsupported”.
    var status: String?
    /// JPEG. Nil unless `status` is “taken”.
    var image: Data?
    var hash: String?
    /// Seconds since 1970 on the device's clock, which its requests use too.
    var takenAt: Double?
}
