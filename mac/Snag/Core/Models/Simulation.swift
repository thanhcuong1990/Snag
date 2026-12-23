import CryptoKit
import Foundation

/// The conditions an app runs under, as the SDKs read them. Both nil means none.
struct SimulationMessage: Codable, Equatable, Sendable {
    var badDay: BadDay?
    var replay: ReplayMessage?
}

/// Makes some of an app's requests slow or fail.
struct BadDay: Codable, Equatable, Sendable {

    /// A full URL, where `*` matches any text. Nil matches every request.
    var url: String?
    /// How many of 100 requests lose their connection.
    var lostPercent = 0
    /// How many of 100 requests get one of `statusCodes`.
    var errorPercent = 0
    var statusCodes: [Int] = []
    var delayMs = 0

    static let statusRange = 400...599
    static let maxDelayMs = 60_000

    struct Problem: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    func validate() throws(Problem) {
        if let url {
            guard url.hasPrefix("http://") || url.hasPrefix("https://") || url.hasPrefix("*") else {
                throw Problem(message: "The URL must start with http://, https:// or *, such as */v1/cart.")
            }
            guard !url.contains(where: \.isWhitespace) else { throw Problem(message: "The URL has a space in it.") }
        }
        guard (0...100).contains(lostPercent), (0...100).contains(errorPercent), lostPercent + errorPercent <= 100 else {
            throw Problem(message: "Lost connections and server errors must be 0 to 100%, and 100% at most together.")
        }
        guard (0...Self.maxDelayMs).contains(delayMs) else {
            throw Problem(message: "The delay must be between 0 and \(Self.maxDelayMs) ms.")
        }
        guard statusCodes.allSatisfy(Self.statusRange.contains) else {
            throw Problem(message: "Status codes must be between 400 and 599.")
        }
        guard errorPercent == 0 || !statusCodes.isEmpty else {
            throw Problem(message: "Say which status codes the server errors have, such as 500, 503.")
        }
        guard lostPercent > 0 || errorPercent > 0 || delayMs > 0 else {
            throw Problem(message: "Set a delay, lost connections or server errors.")
        }
    }

    /// Such as "800 ms slower, 10% lost, 20% errors (500, 503)".
    var summary: String {
        var parts: [String] = []
        if delayMs > 0 { parts.append("\(delayMs) ms slower") }
        if lostPercent > 0 { parts.append("\(lostPercent)% lost") }
        if errorPercent > 0 { parts.append("\(errorPercent)% errors (\(statusCodes.map(String.init).joined(separator: ", ")))") }
        if let url { parts.append("only \(url)") }
        return parts.joined(separator: ", ")
    }
}

/// A saved session as the SDKs read it.
struct ReplayMessage: Codable, Equatable, Sendable {
    let id: String
    let entries: [SavedSession.Entry]
    /// Whether a request that is not in the session goes to the server instead of failing.
    let asksServer: Bool
}

/// The responses of one flow, kept so an app can run it again without a server.
struct SavedSession: Equatable, Sendable {

    struct Info: Codable, Equatable, Identifiable, Sendable {
        let id: String
        var name: String
        let app: String?
        let bundleId: String?
        let savedAt: Date
        let requests: Int
        /// Requests left out because Snag has no complete response for them.
        let skipped: Int
        let bytes: Int
    }

    struct Entry: Codable, Equatable, Sendable {
        let method: String
        let url: String
        /// The GraphQL operation, because all of them share one URL.
        let operation: String?
        /// SHA-256 of the request body, in lowercase hex.
        let requestHash: String?
        let statusCode: Int
        let headers: [String: String]
        let body: Data
        let delayMs: Int
    }

    let info: Info
    /// In the order the app sent them.
    let entries: [Entry]

    /// The SDKs refuse a message over 50 MB, and bodies grow by a third on the way.
    static let maxBodyBytes = 20 * 1_048_576

    struct Problem: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    /// Keeps what the server answered to `calls`, oldest first. API responses go first when not everything fits.
    init(name: String, app: String?, bundleId: String?, calls: [RunComparison.Call], now: Date = Date()) throws(Problem) {
        let api = RunFilter()
        let candidates = calls.filter { !$0.info.isSimulated && $0.info.resentFrom == nil }
        var kept: [Int: Entry] = [:]
        var bytes = 0
        for wantsAPI in [true, false] {
            for (index, call) in candidates.enumerated() where api.includes(call.info) == wantsAPI {
                guard let entry = Self.entry(call.info) else { continue }
                guard bytes + entry.body.count <= Self.maxBodyBytes else {
                    guard !wantsAPI else {
                        throw Problem(message: "The API responses are larger than \(Self.maxBodyBytes / 1_048_576) MB together. Save a shorter run.")
                    }
                    continue
                }
                bytes += entry.body.count
                kept[index] = entry
            }
        }
        guard !kept.isEmpty else { throw Problem(message: "None of these requests has a complete response to save.") }
        entries = kept.sorted { $0.key < $1.key }.map(\.value)
        info = Info(
            id: UUID().uuidString, name: name, app: app, bundleId: bundleId, savedAt: now,
            requests: kept.count, skipped: candidates.count - kept.count, bytes: bytes)
    }

    init(info: Info, entries: [Entry]) {
        self.info = info
        self.entries = entries
    }

    private static func entry(_ info: SnagRequestInfo) -> Entry? {
        guard let method = info.requestMethod?.rawValue, let url = info.url, let status = info.statusCode.flatMap({ Int($0) }),
              info.endDate != nil, !info.isResponseBodyIncomplete else { return nil }
        var body = Data()
        if let base64 = info.responseData {
            guard let data = Data(base64Encoded: base64) else { return nil }
            body = data
        }
        let requestBody = info.requestBody.flatMap { Data(base64Encoded: $0) } ?? Data()
        let headers = (info.responseHeaders ?? [:]).filter { !MockRule.transportHeaders.contains($0.key.lowercased()) }
        return Entry(
            method: method, url: url, operation: RunComparison.Endpoint(info).operation,
            requestHash: requestBody.isEmpty ? nil : SHA256.hash(data: requestBody).map { String(format: "%02x", $0) }.joined(),
            statusCode: status, headers: headers, body: body, delayMs: 0)
    }
}
