import Foundation

/// A query that lists or changes mock rules.
enum MockQuery: Equatable, Sendable {

    struct New: Equatable, Sendable {
        /// The captured request whose response to start from.
        var from: String?
        var bundle: String?
        var device: String?
        var url: String?
        /// `ANY` matches every method.
        var method: String?
        var statusCode: Int?
        var delayMs: Int?
        var headers: [String: String] = [:]
        var body: String?
    }

    case list
    case add(New)
    /// Nil `id` means every rule.
    case set(id: String?, isOn: Bool)
    case remove(id: String?)

    static let commandNames = ["mocks", "mock_add", "mock_set", "mock_remove"]
    private static let everyRule = "all"

    /// Nil when the query's command is not about mocks.
    static func parse(_ data: Data) throws(QueryError) -> MockQuery? {
        guard let object = try? JSONSerialization.boundedObject(with: data), let fields = object as? [String: Any],
              let command = (fields["command"] as? String)?.lowercased(), commandNames.contains(command) else { return nil }
        let reader = FieldReader(fields: fields)
        switch command {
        case "mocks":
            try reader.allow([])
            return .list
        case "mock_set":
            try reader.allow(["id", "on"])
            guard let isOn = try reader.bool("on") else { throw .badRequest("“mock_set” needs “on”, true or false.") }
            return .set(id: try ruleId(reader, command), isOn: isOn)
        case "mock_remove":
            try reader.allow(["id"])
            return .remove(id: try ruleId(reader, command))
        default:
            try reader.allow(["from", "bundle", "device", "url", "method", "statusCode", "delayMs", "headers", "body"])
            var new = New()
            new.from = try reader.string("from")
            new.bundle = try reader.string("bundle")
            new.device = try reader.string("device")
            new.url = try reader.string("url")
            new.method = try reader.string("method")?.uppercased()
            new.statusCode = try reader.integer("statusCode", in: MockRule.statusCodes)
            new.delayMs = try reader.integer("delayMs", in: 0...MockRule.maxDelayMs)
            if let value = fields["headers"] {
                guard let headers = value as? [String: String] else {
                    throw .badRequest("“headers” must be an object of strings.")
                }
                new.headers = headers
            }
            if let value = fields["body"] {
                guard let text = value as? String else { throw .badRequest("“body” must be a string. Send JSON as text.") }
                new.body = text
            }
            if new.from == nil, new.url == nil || new.bundle == nil {
                throw .badRequest("“mock_add” needs “from” with a request id, or both “bundle” and “url”.")
            }
            return .add(new)
        }
    }

    private static func ruleId(_ reader: FieldReader, _ command: String) throws(QueryError) -> String? {
        guard let id = try reader.string("id") else { throw .badRequest("“\(command)” needs the mock’s “id”, or “all”.") }
        return id == everyRule ? nil : id
    }
}

/// Reads typed fields of a query object.
struct FieldReader {
    let fields: [String: Any]

    func allow(_ names: Set<String>) throws(QueryError) {
        if let unknown = fields.keys.filter({ $0 != "command" && !names.contains($0) }).sorted().first {
            throw .badRequest("Unknown query field “\(unknown)”.")
        }
    }

    func string(_ key: String) throws(QueryError) -> String? {
        guard let value = fields[key] else { return nil }
        guard let text = value as? String else { throw .badRequest("“\(key)” must be a string.") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Empty when the field is missing.
    func strings(_ key: String) throws(QueryError) -> [String] {
        guard let value = fields[key] else { return [] }
        guard let texts = value as? [String], !texts.contains("") else {
            throw .badRequest("“\(key)” must be a list of texts, none of them empty.")
        }
        return texts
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

    func bool(_ key: String) throws(QueryError) -> Bool? {
        guard let value = fields[key] else { return nil }
        guard let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
            throw .badRequest("“\(key)” must be true or false.")
        }
        return flag.boolValue
    }
}
