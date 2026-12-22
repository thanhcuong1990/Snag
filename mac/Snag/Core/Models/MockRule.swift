import Foundation

/// A response Snag returns to one app on one device instead of the server's.
struct MockRule: Codable, Equatable, Identifiable, Sendable {

    struct Target: Codable, Equatable, Sendable {
        var bundleId: String
        var deviceId: String
        var appName: String?
        var deviceName: String?

        var clientKey: String? { SnagClientKey.make(deviceId: deviceId, bundleId: bundleId) }

        var title: String { "\(appName ?? bundleId) · \(deviceName ?? deviceId)" }
    }

    var id = UUID().uuidString
    var target: Target
    /// Nil matches every method.
    var method: String?
    /// A full URL. `*` matches any text, and a pattern without `?` ignores the query.
    var url: String
    var statusCode = 200
    var headers: [String: String] = [:]
    var body = Data()
    var delayMs = 0
    var isOn = true

    nonisolated static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"]
    nonisolated static let statusCodes = 200...599
    nonisolated static let maxDelayMs = 120_000
    nonisolated static let maxBodyBytes = 5 * 1_048_576

    /// Headers that describe how the server sent the body, which a mocked body no longer matches.
    private nonisolated static let transportHeaders: Set<String> = [
        "content-encoding", "content-length", "transfer-encoding", "connection", "keep-alive",
    ]

    // MARK: - Validation

    struct Problem: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    nonisolated func validate() throws(Problem) {
        guard url.hasPrefix("http://") || url.hasPrefix("https://") || url.hasPrefix("*") else {
            throw Problem(message: "The URL must start with http://, https:// or *, such as */v1/cart.")
        }
        guard !url.contains(where: \.isWhitespace) else {
            throw Problem(message: "The URL has a space in it.")
        }
        guard !url.contains("#") else {
            throw Problem(message: "Remove the # part of the URL. Apps do not send it.")
        }
        if let method, !Self.methods.contains(method) {
            throw Problem(message: "Unknown method “\(method)”. Use one of: \(Self.methods.joined(separator: ", ")).")
        }
        guard Self.statusCodes.contains(statusCode) else {
            throw Problem(message: "The status must be between 200 and 599.")
        }
        guard (0...Self.maxDelayMs).contains(delayMs) else {
            throw Problem(message: "The delay must be between 0 and \(Self.maxDelayMs) ms.")
        }
        guard body.count <= Self.maxBodyBytes else {
            throw Problem(message: "The body is larger than \(Self.maxBodyBytes / 1_048_576) MB.")
        }
        for (name, value) in headers {
            guard !name.isEmpty, name.utf8.allSatisfy({ (0x21...0x7E).contains($0) && $0 != UInt8(ascii: ":") }) else {
                throw Problem(message: "“\(name)” is not a valid header name.")
            }
            guard value.utf8.allSatisfy({ (0x20...0x7E).contains($0) || $0 == 0x09 }) else {
                throw Problem(message: "The value of “\(name)” has characters a header cannot carry.")
            }
        }
    }

    // MARK: - From a captured request

    /// A rule that repeats what the server answered to `packet`.
    static func copying(_ packet: SnagPacket) throws(Problem) -> MockRule {
        guard let info = packet.requestInfo, let url = info.url else {
            throw Problem(message: "This request has no URL.")
        }
        guard let bundleId = packet.project?.bundleId, let deviceId = packet.device?.deviceId else {
            throw Problem(message: "This request does not say which app and device sent it.")
        }
        var rule = MockRule(
            target: Target(
                bundleId: bundleId, deviceId: deviceId,
                appName: packet.project?.projectName, deviceName: packet.device?.deviceName),
            method: info.requestMethod?.rawValue,
            url: String(url.prefix { $0 != "#" }))
        guard let code = info.statusCode.flatMap({ Int($0) }) else { return rule }
        rule.statusCode = code
        rule.headers = (info.responseHeaders ?? [:]).filter { !transportHeaders.contains($0.key.lowercased()) }
        if let base64 = info.responseData {
            guard let body = Data(base64Encoded: base64) else {
                throw Problem(message: "The device sent a body that is not valid base64.")
            }
            rule.body = body
        }
        return rule
    }

    /// Sets `Content-Type` from the body when no header names one.
    nonisolated mutating func fillContentType() {
        guard !body.isEmpty, !headers.keys.contains(where: { $0.lowercased() == "content-type" }) else { return }
        let isJSON = (try? JSONSerialization.jsonObject(with: body)) != nil
        headers["Content-Type"] = isJSON ? "application/json" : "text/plain; charset=utf-8"
    }

    /// Whether both rules answer the same requests.
    nonisolated func hasSameMatch(as other: MockRule) -> Bool {
        target.bundleId.lowercased() == other.target.bundleId.lowercased()
            && target.deviceId.lowercased() == other.target.deviceId.lowercased()
            && method == other.method && url == other.url
    }
}

/// A rule as the SDKs read it.
struct MockRuleMessage: Codable, Equatable, Sendable {
    let id: String
    let method: String?
    let url: String
    let statusCode: Int
    let headers: [String: String]
    let body: Data
    let delayMs: Int

    init(_ rule: MockRule) {
        id = rule.id
        method = rule.method
        url = rule.url
        statusCode = rule.statusCode
        headers = rule.headers
        body = rule.body
        delayMs = rule.delayMs
    }
}
