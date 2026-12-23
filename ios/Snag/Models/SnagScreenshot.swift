import Foundation

/// The app's screen, sent when the desktop app asks for it. In that request only `hash` is set: the picture it already has.
struct SnagScreenshot: Codable, Sendable {

    enum Status: String, Codable, Sendable {
        case taken, unchanged, inactive
    }

    var status: Status?
    /// JPEG. Nil unless `status` is `taken`.
    var image: Data?
    var hash: String?
    /// Seconds since 1970 on this device's clock, which its requests use too.
    var takenAt: Double?
}
