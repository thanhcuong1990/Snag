import Foundation

/// Conditions the desktop app wants this app to run under.
struct SnagSimulation: Codable, Equatable, Sendable {
    var badDay: SnagBadDay?
    var replay: SnagReplay?
}

/// Makes some requests slow or fail.
struct SnagBadDay: Codable, Equatable, Sendable {
    /// A full URL, where `*` matches any text. Nil matches every request.
    var url: String?
    /// How many of 100 requests lose their connection.
    var lostPercent: Int
    /// How many of 100 requests get one of `statusCodes`.
    var errorPercent: Int
    var statusCodes: [Int]
    var delayMs: Int
}

/// A recorded session that answers requests instead of the server.
struct SnagReplay: Codable, Equatable, Sendable {

    struct Entry: Codable, Equatable, Sendable {
        var method: String
        var url: String
        /// The GraphQL operation, because all of them share one URL.
        var operation: String?
        /// SHA-256 of the request body, in lowercase hex.
        var requestHash: String?
        var statusCode: Int
        var headers: [String: String]
        var body: Data
        var delayMs: Int
    }

    var id: String
    /// In the order they were recorded.
    var entries: [Entry]
    /// Whether a request that was not recorded goes to the server instead of failing.
    var asksServer: Bool
}
