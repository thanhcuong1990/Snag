import Foundation

/// Parsed JSON that compares by value and keeps `true` apart from `1`.
enum JSONValue: Equatable, Sendable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(NSNumber)
    case bool(Bool)
    case null

    /// Nil when `data` is not JSON or is nested too deeply.
    nonisolated init?(data: Data) {
        guard let object = try? JSONSerialization.boundedObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        self.init(object as AnyObject)
    }

    /// Reads types from Core Foundation, because casts with `as?` took most of the time on large bodies.
    private nonisolated init(_ object: AnyObject) {
        switch CFGetTypeID(object) {
        case CFStringGetTypeID():
            self = .string(unsafeDowncast(object, to: NSString.self) as String)
        case CFBooleanGetTypeID():
            self = .bool(unsafeDowncast(object, to: NSNumber.self).boolValue)
        case CFNumberGetTypeID():
            self = .number(unsafeDowncast(object, to: NSNumber.self))
        case CFDictionaryGetTypeID():
            let source = unsafeDowncast(object, to: NSDictionary.self)
            var members: [String: JSONValue] = [:]
            members.reserveCapacity(source.count)
            source.enumerateKeysAndObjects { key, value, _ in
                members[unsafeDowncast(key as AnyObject, to: NSString.self) as String] = JSONValue(value as AnyObject)
            }
            self = .object(members)
        case CFArrayGetTypeID():
            let source = unsafeDowncast(object, to: NSArray.self)
            var items: [JSONValue] = []
            items.reserveCapacity(source.count)
            source.enumerateObjects { value, _, _ in items.append(JSONValue(value as AnyObject)) }
            self = .array(items)
        default:
            self = .null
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
