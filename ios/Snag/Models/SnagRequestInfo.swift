import Foundation

public struct SnagRequestInfo: Sendable {
    public var url: URL?
    public var requestHeaders: [String: String]?
    public var requestBody: Data?
    public var requestMethod: String?

    public var responseHeaders: [String: String]?
    public var responseData: Data?
    public var statusCode: String?

    public var startDate: Date?
    public var endDate: Date?

    public var requestBodyTruncated: Bool?
    public var responseBodyTruncated: Bool?

    /// Why the request failed, as the device reported it.
    public var error: String?

    /// The mock rule that answered this request.
    public var mockId: String?

    /// What the desktop app's test conditions did: delayed, failed, replayed or not_recorded.
    public var simulated: String?

    /// The app's functions that led to this request, innermost first, as linker symbols.
    public var caller: [String]?

    /// Where the time went, one entry per request the task sent. Known once the request ended.
    public var timing: [SnagRequestTiming]?

    public init() {}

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
        case requestBodyTruncated
        case responseBodyTruncated
        case mockId
        case simulated
        case error
        case caller
        case timing
    }
}

extension SnagRequestInfo: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.url = try container.decodeIfPresent(URL.self, forKey: .url)
        self.requestHeaders = try container.decodeIfPresent([String: String].self, forKey: .requestHeaders)
        self.requestBody = try container.decodeIfPresent(Data.self, forKey: .requestBody)
        self.requestMethod = try container.decodeIfPresent(String.self, forKey: .requestMethod)
        self.responseHeaders = try container.decodeIfPresent([String: String].self, forKey: .responseHeaders)
        self.responseData = try container.decodeIfPresent(Data.self, forKey: .responseData)

        if let statusCodeInt = try? container.decodeIfPresent(Int.self, forKey: .statusCode) {
            self.statusCode = String(statusCodeInt)
        } else {
            self.statusCode = try container.decodeIfPresent(String.self, forKey: .statusCode)
        }

        self.startDate = try container.decodeIfPresent(Date.self, forKey: .startDate)
        self.endDate = try container.decodeIfPresent(Date.self, forKey: .endDate)
        self.requestBodyTruncated = try container.decodeIfPresent(Bool.self, forKey: .requestBodyTruncated)
        self.responseBodyTruncated = try container.decodeIfPresent(Bool.self, forKey: .responseBodyTruncated)
        self.mockId = try container.decodeIfPresent(String.self, forKey: .mockId)
        self.simulated = try container.decodeIfPresent(String.self, forKey: .simulated)
        self.error = try container.decodeIfPresent(String.self, forKey: .error)
        self.caller = try container.decodeIfPresent([String].self, forKey: .caller)
        self.timing = try container.decodeIfPresent([SnagRequestTiming].self, forKey: .timing)
    }

    public nonisolated func encode(to encoder: Encoder) throws {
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
        try container.encodeIfPresent(requestBodyTruncated, forKey: .requestBodyTruncated)
        try container.encodeIfPresent(responseBodyTruncated, forKey: .responseBodyTruncated)
        try container.encodeIfPresent(mockId, forKey: .mockId)
        try container.encodeIfPresent(simulated, forKey: .simulated)
        try container.encodeIfPresent(error, forKey: .error)
        try container.encodeIfPresent(caller, forKey: .caller)
        try container.encodeIfPresent(timing, forKey: .timing)
    }
}

