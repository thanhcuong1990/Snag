import Foundation

/// One query read from the query socket, validated before any data is touched.
struct QueryRequest: Equatable, Sendable {

    enum Command: String, CaseIterable, Sendable {
        case status, devices, requests, request, logs, compare
    }

    var command: Command
    var device: String?
    var bundle: String?
    var url: String?
    var method: String?
    var status: [StatusFilter] = []
    var since: Date?
    var search: String?
    var level: String?
    var id: String?
    /// The request to compare `id` with.
    var other: String?
    var limit: Int?
    var maxBodyBytes: Int?
    /// Return secrets as captured instead of masked.
    var reveal = false

    static let defaultRequestLimit = 50
    static let defaultLogLimit = 100
    /// Differences listed in each section of a comparison.
    static let defaultCompareLimit = 100
    static let maxLimit = 2_000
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
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw .badRequest("The query is not valid JSON: \(error.localizedDescription)")
        }
        guard let fields = object as? [String: Any] else {
            throw .badRequest("The query must be a JSON object.")
        }
        let known: Set<String> = [
            "command", "device", "bundle", "url", "method", "status", "since",
            "search", "level", "id", "other", "limit", "maxBodyBytes", "reveal",
        ]
        if let unknown = fields.keys.filter({ !known.contains($0) }).sorted().first {
            throw .badRequest("Unknown query field “\(unknown)”.")
        }

        func string(_ key: String) throws(QueryError) -> String? {
            guard let value = fields[key] else { return nil }
            guard let text = value as? String else { throw .badRequest("“\(key)” must be a string.") }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        func integer(_ key: String, in range: ClosedRange<Int>) throws(QueryError) -> Int? {
            guard let value = fields[key] else { return nil }
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let int = Int(exactly: number.doubleValue) else {
                throw .badRequest("“\(key)” must be a whole number.")
            }
            guard range.contains(int) else {
                throw .badRequest("“\(key)” must be between \(range.lowerBound) and \(range.upperBound).")
            }
            return int
        }

        guard let commandName = try string("command") else {
            throw .badRequest("The query has no “command”.")
        }
        guard let command = Command(rawValue: commandName.lowercased()) else {
            let names = Command.allCases.map(\.rawValue).joined(separator: ", ")
            throw .badRequest("Unknown command “\(commandName)”. Use one of: \(names).")
        }

        var request = QueryRequest(command: command)
        request.device = try string("device")
        request.bundle = try string("bundle")
        request.url = try string("url")
        request.method = try string("method")?.uppercased()
        request.search = try string("search")
        request.level = try string("level")
        request.id = try string("id")
        request.other = try string("other")
        request.limit = try integer("limit", in: 1...maxLimit)
        request.maxBodyBytes = try integer("maxBodyBytes", in: 0...maxBodyBytesCeiling)
        if let reveal = fields["reveal"] {
            guard let flag = reveal as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
                throw .badRequest("“reveal” must be true or false.")
            }
            request.reveal = flag.boolValue
        }
        if let status = try string("status") {
            request.status = try parseStatus(status)
        }
        if let since = try string("since") {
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
        if let unit = text.last, let seconds = units[unit], let amount = Double(text.dropLast()), amount >= 0 {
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

    var errorDescription: String? {
        switch self {
        case .badRequest(let message), .notFound(let message): return message
        }
    }

    var code: String {
        switch self {
        case .badRequest: return "bad_request"
        case .notFound: return "not_found"
        }
    }
}
