import Foundation

/// The fields an endpoint's JSON responses had so far, and their types. It holds no values.
struct APIShape: Codable, Equatable, Sendable {

    enum ValueType: String, Codable, Comparable, Sendable {
        case object, array, string, number, bool, null

        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    struct Field: Codable, Equatable, Sendable {
        var types: Set<ValueType> = []
        /// How often the field was there, null included.
        var seen = 0
        /// How often it was an object, so how often its own fields could be there.
        var objects = 0
    }

    struct Difference: Equatable, Sendable {
        let kind: APIChange.Kind
        let path: String
        let before: String?
        let after: String?
    }

    private(set) var responses = 0
    /// By path, such as `$.items[].price`.
    private(set) var fields: [String: Field] = [:]

    /// A field must have been in this many responses before its absence or a null is worth reporting.
    static let minimumResponses = 5
    /// An object with more keys than this maps ids to values, so its keys are not fields.
    static let maxKeys = 60
    /// Learning stops at this many fields.
    static let maxFields = 3_000

    init() {}

    init(_ value: JSONValue) {
        responses = 1
        add([value], at: "$")
    }

    /// Adds the values found at one path together, so a long list costs one path per field.
    private mutating func add(_ values: [JSONValue], at path: String) {
        guard fields[path] != nil || fields.count < Self.maxFields else { return }
        var field = fields[path] ?? Field()
        field.seen += values.count
        var members: [String: [JSONValue]] = [:]
        var items: [JSONValue] = []
        for value in values {
            field.types.insert(value.shapeType)
            switch value {
            case .object(let object):
                field.objects += 1
                let isMap = object.count > Self.maxKeys
                for (key, member) in object {
                    let isKnownName = !isMap && members[key] != nil
                    let name = isKnownName || !(isMap || EndpointHistory.isIdentifier(key[...])) ? key : "{key}"
                    members[name, default: []].append(member)
                }
            case .array(let array): items += array
            default: break
            }
        }
        fields[path] = field
        if !items.isEmpty { add(items, at: path + "[]") }
        for (name, member) in members { add(member, at: path + "." + name) }
    }

    /// Adds what a later response showed.
    mutating func merge(_ other: APIShape) {
        responses += other.responses
        for (path, field) in other.fields {
            guard var known = fields[path] else {
                if fields.count < Self.maxFields { fields[path] = field }
                continue
            }
            known.types.formUnion(field.types)
            known.seen += field.seen
            known.objects += field.objects
            fields[path] = known
        }
    }

    /// How `new` breaks with every response before it.
    func differences(in new: APIShape) -> [Difference] {
        var found: [Difference] = []
        for (path, field) in new.fields {
            guard let known = fields[path] else {
                if let parent = Self.parent(of: path), !path.hasSuffix(".{key}"), fields.count < Self.maxFields,
                   responses >= Self.minimumResponses, (fields[parent]?.objects ?? 0) > 0 {
                    found.append(Difference(kind: .added, path: path, before: nil, after: Self.name(field.types)))
                }
                continue
            }
            let types = field.types.subtracting(known.types)
            let knownTypes = known.types.subtracting([.null])
            guard !types.isEmpty, !knownTypes.isEmpty else { continue }
            if types == [.null] {
                guard responses >= Self.minimumResponses else { continue }
                found.append(Difference(kind: .nullable, path: path, before: Self.name(known.types), after: "null"))
            } else {
                found.append(Difference(
                    kind: .type, path: path, before: Self.name(knownTypes), after: Self.name(types.subtracting([.null]))))
            }
        }
        guard responses >= Self.minimumResponses else { return found.sorted { $0.path < $1.path } }
        for (path, known) in fields where !path.hasSuffix(".{key}") {
            guard let parent = Self.parent(of: path), let before = fields[parent], let now = new.fields[parent], now.objects > 0,
                  known.seen == before.objects, (new.fields[path]?.seen ?? 0) < now.objects else { continue }
            found.append(Difference(kind: .missing, path: path, before: Self.name(known.types), after: nil))
        }
        return found.sorted { $0.path < $1.path }
    }

    /// Whether an object that can have the field at `path` lacked it.
    func isMissingSomewhere(_ path: String) -> Bool {
        guard let parent = Self.parent(of: path), let objects = fields[parent]?.objects else { return false }
        return (fields[path]?.seen ?? 0) < objects
    }

    /// The object a field belongs to. Nil for the root and for the items of an array.
    static func parent(of path: String) -> String? {
        guard !path.hasSuffix("[]"), let dot = path.lastIndex(of: ".") else { return nil }
        return String(path[..<dot])
    }

    static func name(_ types: Set<ValueType>) -> String {
        types.sorted().map(\.rawValue).joined(separator: " or ")
    }
}

extension JSONValue {
    var shapeType: APIShape.ValueType {
        switch self {
        case .object: .object
        case .array: .array
        case .string: .string
        case .number: .number
        case .bool: .bool
        case .null: .null
        }
    }
}

/// A response that no longer fits what an endpoint answered before.
struct APIChange: Codable, Equatable, Identifiable, Sendable {

    enum Kind: String, Codable, CaseIterable, Sendable {
        case type, missing, nullable, added

        /// Whether an app that worked before can break.
        var canBreak: Bool { self != .added }
    }

    let id: UUID
    let kind: Kind
    let bundleId: String
    let app: String?
    let endpoint: RunComparison.Endpoint
    let path: String
    let before: String?
    let after: String?
    /// The request whose response showed it.
    let requestId: String
    let time: Date

    /// One sentence. `localize` translates its English formats.
    func message(_ localize: (String) -> String) -> String {
        switch kind {
        case .type: String(format: localize("Was %1$@, now %2$@"), before ?? "", after ?? "")
        case .missing: String(format: localize("No longer there (was %@)"), before ?? "")
        case .nullable: String(format: localize("Null for the first time (was %@)"), before ?? "")
        case .added: String(format: localize("New field (%@)"), after ?? "")
        }
    }
}
