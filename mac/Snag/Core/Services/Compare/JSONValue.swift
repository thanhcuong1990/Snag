import Foundation

/// Parsed JSON that compares by value and keeps `true` apart from `1`.
enum JSONValue: Equatable, Sendable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(NSNumber)
    case bool(Bool)
    case null

    /// Nil when `data` is not JSON.
    nonisolated init?(data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        self.init(object)
    }

    private nonisolated init(_ object: Any) {
        switch object {
        case let members as [String: Any]: self = .object(members.mapValues(JSONValue.init))
        case let items as [Any]: self = .array(items.map(JSONValue.init))
        case let text as String: self = .string(text)
        case let number as NSNumber:
            self = CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .number(number)
        default: self = .null
        }
    }

    /// Compact JSON with sorted keys.
    nonisolated var text: String {
        switch self {
        case .object(let members):
            let pairs = members.keys.sorted().map { Self.quoted($0) + ":" + (members[$0]?.text ?? "null") }
            return "{" + pairs.joined(separator: ",") + "}"
        case .array(let items): return "[" + items.map(\.text).joined(separator: ",") + "]"
        case .string(let text): return Self.quoted(text)
        case .number(let number): return number.stringValue
        case .bool(let flag): return flag ? "true" : "false"
        case .null: return "null"
        }
    }

    nonisolated static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case _ where scalar.value < 0x20: result += String(format: "\\u%04x", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}
