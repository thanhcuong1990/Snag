import Foundation

/// One query read from the query socket, validated before any data is touched.
struct QueryRequest: Equatable, Sendable {

    enum Command: String, CaseIterable, Sendable {
        case status, devices, requests, request, logs, compare, wait
    }

    var command: Command
    var device: String?
    var bundle: String?
    var url: String?
    var method: String?
    var status: [StatusFilter] = []
    var kind: RequestKind?
    var since: Date?
    var search: String?
    var level: String?
    var id: String?
    /// The request to compare `id` with.
    var other: String?
    var limit: Int?
    var maxBodyBytes: Int?
    /// How long `wait` waits for a match.
    var timeoutSeconds: Int?
    /// Return secrets as captured instead of masked.
    var reveal = false

    static let defaultRequestLimit = 50
    static let defaultLogLimit = 100
    /// Differences listed in each section of a comparison.
    static let defaultCompareLimit = 100
    static let maxLimit = RequestLimit.requests + RequestLimit.media
    static let defaultWaitSeconds = 30
    static let maxWaitSeconds = 120
    static let defaultMaxBodyBytes = 64 * 1024
    static let maxBodyBytesCeiling = 10 * 1024 * 1024

    enum StatusFilter: Equatable, Sendable {
        case exact(String)
        case classOf(Character)
        case pending
        case timeout
    }

    init(command: Command) {
        self.command = command
    }

    /// Parses one JSON object, resolving a relative `since` against `now`.
    static func parse(_ data: Data, now: Date) throws(QueryError) -> QueryRequest {
        let object: Any
        do {
            object = try JSONSerialization.boundedObject(with: data)
        } catch {
            throw .badRequest("The query is not valid JSON: \(error.localizedDescription)")
        }
        guard let fields = object as? [String: Any] else {
            throw .badRequest("The query must be a JSON object.")
        }
        let reader = FieldReader(fields: fields)
        try reader.allow([
            "device", "bundle", "url", "method", "status", "type", "since",
            "search", "level", "id", "other", "limit", "maxBodyBytes", "reveal", "timeoutSeconds",
        ])

        guard let commandName = try reader.string("command") else {
            throw .badRequest("The query has no “command”.")
        }
        guard let command = Command(rawValue: commandName.lowercased()) else {
            let names = (Command.allCases.map(\.rawValue) + MockQuery.commandNames + [ResendQuery.commandName, RunQuery.commandName]
                + InsightQuery.Command.allCases.map(\.rawValue) + SimulationQuery.commandNames
                + BreakQuery.commandNames + StoryQuery.commandNames).joined(separator: ", ")
            throw .badRequest("Unknown command “\(commandName)”. Use one of: \(names).")
        }

        var request = QueryRequest(command: command)
        request.device = try reader.string("device")
        request.bundle = try reader.string("bundle")
        request.url = try reader.string("url")
        request.method = try reader.string("method")?.uppercased()
        request.search = try reader.string("search")
        request.level = try reader.string("level")
        request.id = try reader.string("id")
        request.other = try reader.string("other")
        request.limit = try reader.integer("limit", in: 1...maxLimit)
        request.maxBodyBytes = try reader.integer("maxBodyBytes", in: 0...maxBodyBytesCeiling)
        request.timeoutSeconds = try reader.integer("timeoutSeconds", in: 1...maxWaitSeconds)
        request.reveal = try reader.bool("reveal") ?? false
        if let status = try reader.string("status") {
            request.status = try parseStatus(status)
        }
        if let type = try reader.string("type") {
            guard let kind = RequestKind(rawValue: type.lowercased()) else {
                throw .badRequest("Unknown type “\(type)”. Use api, media (images, video and audio) or asset (scripts, styles and fonts).")
            }
            request.kind = kind
        }
        if let since = try reader.string("since") {
            request.since = try parseSince(since, now: now)
        }
        if command == .logs, request.bundle != nil {
            throw .badRequest("“logs” takes “device”, not “bundle”: logs carry no app id.")
        }
        if command == .request, request.id == nil {
            throw .badRequest("“request” needs the request’s “id”.")
        }
        if command == .compare, request.id == nil || request.other == nil {
            throw .badRequest("“compare” needs two request ids, “id” and “other”.")
        }
        if command == .wait, request.status.contains(where: { $0 == .pending || $0 == .timeout }) {
            throw .badRequest("“wait” ends when a response arrives, so its “status” takes codes (404) and classes (4xx).")
        }
        return request
    }

    /// Accepts a comma-separated list of `404`, `4xx`, `pending` and `timeout`.
    static func parseStatus(_ text: String) throws(QueryError) -> [StatusFilter] {
        var filters: [StatusFilter] = []
        for raw in text.split(separator: ",") {
            let token = raw.trimmingCharacters(in: .whitespaces).lowercased()
            if token == "pending" {
                filters.append(.pending)
            } else if token == "timeout" {
                filters.append(.timeout)
            } else if token.count == 3, token.hasSuffix("xx"), let first = token.first, ("1"..."5").contains(first) {
                filters.append(.classOf(first))
            } else if token.count == 3, token.allSatisfy(\.isNumber) {
                filters.append(.exact(token))
            } else {
                throw .badRequest("Unknown status “\(token)”. Use a code (404), a class (4xx), pending or timeout.")
            }
        }
        guard !filters.isEmpty else { throw .badRequest("“status” names no status.") }
        return filters
    }

    /// Accepts an ISO 8601 time or an age such as `90s`, `5m`, `2h` or `1d`.
    static func parseSince(_ text: String, now: Date) throws(QueryError) -> Date {
        let units: [Character: Double] = ["s": 1, "m": 60, "h": 3_600, "d": 86_400]
        if let unit = text.last, let seconds = units[unit], let amount = Double(text.dropLast()), amount >= 0, amount.isFinite {
            return now.addingTimeInterval(-amount * seconds)
        }
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        if let date = try? fractional.parse(text) { return date }
        if let date = try? Date.ISO8601FormatStyle().parse(text) { return date }
        throw .badRequest("Unknown time “\(text)”. Use an age (90s, 5m, 2h, 1d) or an ISO 8601 time.")
    }
}

enum QueryError: Error, Equatable, LocalizedError {
    case badRequest(String)
    case notFound(String)
    case notAllowed(String)
    case timeout(String)

    var errorDescription: String? {
        switch self {
        case .badRequest(let message), .notFound(let message), .notAllowed(let message), .timeout(let message):
            return message
        }
    }

    var code: String {
        switch self {
        case .badRequest: return "bad_request"
        case .notFound: return "not_found"
        case .notAllowed: return "not_allowed"
        case .timeout: return "timeout"
        }
    }
}
