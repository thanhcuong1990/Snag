import Cocoa

/// HTTP lets a server define its own methods, so any name is valid.
struct RequestMethod: RawRepresentable, Hashable, Codable, Sendable {
    let rawValue: String

    static let get = RequestMethod(rawValue: "GET")
    static let post = RequestMethod(rawValue: "POST")
    static let put = RequestMethod(rawValue: "PUT")
    static let delete = RequestMethod(rawValue: "DELETE")
    static let patch = RequestMethod(rawValue: "PATCH")
    static let head = RequestMethod(rawValue: "HEAD")
}

/// Immutable once built: packets are decoded on the publisher queue and read on
/// the main actor and in detached rendering tasks, so derived values are computed
/// up front instead of being cached lazily on first read.
final class SnagRequestInfo: Codable, Sendable {

    let url: String?
    let requestHeaders: [String: String]?
    private let storedRequestBody: CapturedBody?
    let requestMethod: RequestMethod?

    let responseHeaders: [String: String]?
    private let storedResponseBody: CapturedBody?

    let statusCode: String?

    let startDate: Date?
    let endDate: Date?

    /// True when the device captured only the start of the response body.
    let responseBodyTruncated: Bool?
    /// The mock rule that answered this request.
    let mockId: String?
    /// What a test condition did to this request: delayed, failed, replayed or not_recorded.
    let simulated: String?
    /// The captured request this one repeats, when Snag sent it for a tool or script.
    let resentFrom: String?
    /// Why the request failed. Nil when it did not, or when the app's SDK is older than 2.4.0.
    let error: String?
    /// The app's functions that led to this request, innermost first, as the device named them.
    let caller: [String]?
    /// Where the time went, one entry per request sent. Nil while the request runs, or when the device did not measure it.
    let timing: [RequestTiming]?

    let requestBodyByteCount: Int
    let responseDataByteCount: Int

    // HTTP header names are case-insensitive (RFC 7230). The original-cased dict
    // is kept for display; these give O(1) lookup by canonical key.
    private let lowercasedRequestHeaders: [String: String]?
    private let lowercasedResponseHeaders: [String: String]?

    private static func lowercasedHeaders(_ headers: [String: String]?) -> [String: String]? {
        guard let headers else { return nil }
        var result: [String: String] = [:]
        result.reserveCapacity(headers.count)
        for (k, v) in headers { result[k.lowercased()] = v }
        return result
    }

    /// The bodies in base64. They are kept compressed, so each read costs a decompression.
    var requestBody: String? { storedRequestBody?.base64 }
    var responseData: String? { storedResponseBody?.base64 }

    /// The decoded bodies. Nil when there is none or it is not valid base64.
    var requestBodyData: Data? { storedRequestBody?.data }
    var responseBodyData: Data? { storedResponseBody?.data }

    var hasResponseData: Bool { storedResponseBody != nil }

    func responseHeader(_ name: String) -> String? {
        lowercasedResponseHeaders?[name.lowercased()]
    }

    func requestHeader(_ name: String) -> String? {
        lowercasedRequestHeaders?[name.lowercased()]
    }

    var responseContentType: String? {
        responseHeader("content-type")
    }

    /// Whether the device sent less of the response body than the app received.
    var isResponseBodyIncomplete: Bool {
        if responseBodyTruncated == true { return true }
        guard responseDataByteCount == 0, requestMethod != .head else { return false }
        return (responseHeader("content-length").flatMap { Int($0) } ?? 0) > 0
    }

    /// Whether Snag answered or changed this request, so it says nothing about the server.
    nonisolated var isSimulated: Bool { mockId != nil || simulated != nil }

    var requestContentType: String? {
        requestHeader("content-type")
    }

    /// The app got no response at all.
    nonisolated var failedWithoutResponse: Bool { statusCode == "ERR" }

    enum CodingKeys: String, CodingKey {
        case url
        case requestHeaders
        case requestBody
        case requestMethod
        case responseHeaders
        case responseData
        case statusCode
        case startDate
        case endDate
        case responseBodyTruncated
        case mockId
        case simulated
        case resentFrom
        case error
        case caller
        case timing
    }

    init(url: String? = nil,
         requestHeaders: [String: String]? = nil,
         requestBody: String? = nil,
         requestMethod: RequestMethod? = nil,
         responseHeaders: [String: String]? = nil,
         responseData: String? = nil,
         statusCode: String? = nil,
         startDate: Date? = nil,
         endDate: Date? = nil,
         responseBodyTruncated: Bool? = nil,
         mockId: String? = nil,
         simulated: String? = nil,
         resentFrom: String? = nil,
         error: String? = nil,
         caller: [String]? = nil,
         timing: [RequestTiming]? = nil,
         requestBodyByteCount: Int? = nil,
         responseDataByteCount: Int? = nil) {
        self.url = url
        self.requestHeaders = requestHeaders
        self.storedRequestBody = requestBody.map { CapturedBody(base64: $0) }
        self.requestMethod = requestMethod
        self.responseHeaders = responseHeaders
        self.storedResponseBody = responseData.map { CapturedBody(base64: $0) }
        self.statusCode = statusCode
        self.startDate = startDate
        self.endDate = endDate
        self.responseBodyTruncated = responseBodyTruncated
        self.mockId = mockId
        self.simulated = simulated
        self.resentFrom = resentFrom
        self.error = error
        self.caller = caller
        self.timing = timing
        self.requestBodyByteCount = requestBodyByteCount ?? storedRequestBody?.byteCount ?? 0
        self.responseDataByteCount = responseDataByteCount ?? storedResponseBody?.byteCount ?? 0
        self.lowercasedRequestHeaders = Self.lowercasedHeaders(requestHeaders)
        self.lowercasedResponseHeaders = Self.lowercasedHeaders(responseHeaders)
    }

    convenience init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Clients send the status code as a number or as a string.
        let statusCode: String?
        if let statusCodeInt = try? container.decodeIfPresent(Int.self, forKey: .statusCode) {
            statusCode = String(statusCodeInt)
        } else {
            statusCode = try container.decodeIfPresent(String.self, forKey: .statusCode)
        }
        self.init(
            url: try container.decodeIfPresent(String.self, forKey: .url),
            requestHeaders: try container.decodeIfPresent([String: String].self, forKey: .requestHeaders),
            requestBody: try container.decodeIfPresent(String.self, forKey: .requestBody),
            requestMethod: try container.decodeIfPresent(RequestMethod.self, forKey: .requestMethod),
            responseHeaders: try container.decodeIfPresent([String: String].self, forKey: .responseHeaders),
            responseData: try container.decodeIfPresent(String.self, forKey: .responseData),
            statusCode: statusCode,
            startDate: try Self.date(in: container, forKey: .startDate),
            endDate: try Self.date(in: container, forKey: .endDate),
            responseBodyTruncated: try container.decodeIfPresent(Bool.self, forKey: .responseBodyTruncated),
            mockId: try container.decodeIfPresent(String.self, forKey: .mockId),
            simulated: try container.decodeIfPresent(String.self, forKey: .simulated),
            resentFrom: try container.decodeIfPresent(String.self, forKey: .resentFrom),
            error: try container.decodeIfPresent(String.self, forKey: .error),
            caller: try container.decodeIfPresent([String].self, forKey: .caller),
            timing: try Self.timing(in: container)
        )
    }

    /// Durations in milliseconds overflow an Int for dates further away than this.
    private static let maxDateInterval: TimeInterval = 1e14

    private static func date(in container: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) throws -> Date? {
        guard let date = try container.decodeIfPresent(Date.self, forKey: key) else { return nil }
        guard abs(date.timeIntervalSinceReferenceDate) <= maxDateInterval else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: container, debugDescription: "The date \(date.timeIntervalSince1970) is out of range.")
        }
        return date
    }

    private static func timing(in container: KeyedDecodingContainer<CodingKeys>) throws -> [RequestTiming]? {
        let timing = try container.decodeIfPresent([RequestTiming].self, forKey: .timing)
        for phase in timing?.flatMap(\.phases) ?? [] {
            guard phase.start <= phase.end, abs(phase.start.timeIntervalSinceReferenceDate) <= maxDateInterval,
                  abs(phase.end.timeIntervalSinceReferenceDate) <= maxDateInterval else {
                throw DecodingError.dataCorruptedError(
                    forKey: .timing, in: container, debugDescription: "The phase \(phase.name) has an invalid time.")
            }
        }
        return timing
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encodeIfPresent(requestHeaders, forKey: .requestHeaders)
        try container.encodeIfPresent(requestBody, forKey: .requestBody)
        try container.encodeIfPresent(requestMethod, forKey: .requestMethod)
        try container.encodeIfPresent(responseHeaders, forKey: .responseHeaders)
        try container.encodeIfPresent(responseData, forKey: .responseData)
        try container.encodeIfPresent(statusCode, forKey: .statusCode)
        try container.encodeIfPresent(startDate, forKey: .startDate)
        try container.encodeIfPresent(endDate, forKey: .endDate)
        try container.encodeIfPresent(responseBodyTruncated, forKey: .responseBodyTruncated)
        try container.encodeIfPresent(mockId, forKey: .mockId)
        try container.encodeIfPresent(simulated, forKey: .simulated)
        try container.encodeIfPresent(resentFrom, forKey: .resentFrom)
        try container.encodeIfPresent(error, forKey: .error)
        try container.encodeIfPresent(caller, forKey: .caller)
        try container.encodeIfPresent(timing, forKey: .timing)
    }
}
