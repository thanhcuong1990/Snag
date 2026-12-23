import Foundation

/// One change to a real response, to see how the app copes with it.
struct BreakCase: Equatable, Identifiable, Sendable {

    enum Change: String, CaseIterable, Codable, Sendable {
        case null, missing, empty, long, negative, unknown, type

        /// The ones a server sends now and then. The others often break an app that is fine in practice.
        static let common: Set<Change> = [.null, .missing, .empty, .long]

        var title: String {
            switch self {
            case .null: "Null"
            case .missing: "Missing"
            case .empty: "Empty"
            case .long: "Long Text"
            case .negative: "Negative Number"
            case .unknown: "Unknown Value"
            case .type: "Wrong Type"
            }
        }
    }

    /// One step from a value to a value inside it.
    enum Step: Hashable, Sendable {
        case key(String)
        /// Every item of a list.
        case items
    }

    let id: Int
    let change: Change
    let steps: [Step]

    /// Such as `$.items[].price`.
    var path: String {
        steps.reduce("$") { path, step in
            switch step {
            case .key(let name): path + "." + name
            case .items: path + "[]"
            }
        }
    }

    static let longText = String(repeating: "Long text to see how the screen copes. ", count: 15)
    static let unknownText = "snag_unknown_value"

    // MARK: - Making the list

    /// The changes worth trying on `value`, the ones near the top first and every kind early on.
    static func cases(for value: JSONValue, changes: Set<Change> = Change.common, field: String? = nil) -> [BreakCase] {
        var places: [(steps: [Step], types: Set<APIShape.ValueType>, isEmpty: Bool)] = []
        var index: [[Step]: Int] = [:]
        func visit(_ value: JSONValue, _ steps: [Step]) {
            if let known = index[steps] {
                places[known].types.insert(value.shapeType)
                places[known].isEmpty = places[known].isEmpty && value.isEmpty
            } else {
                index[steps] = places.count
                places.append((steps, [value.shapeType], value.isEmpty))
            }
            switch value {
            case .object(let members):
                // The keys of a large object are ids, so one of them stands for all.
                let keys = members.count > APIShape.maxKeys ? Array(members.keys.sorted().prefix(1)) : members.keys.sorted()
                for key in keys { if let member = members[key] { visit(member, steps + [.key(key)]) } }
            case .array(let items):
                for item in items { visit(item, steps + [.items]) }
            default: break
            }
        }
        visit(value, [])
        // Stable, so fields of one depth keep their order.
        let ordered = places.enumerated().sorted { ($0.element.steps.count, $0.offset) < ($1.element.steps.count, $1.offset) }.map(\.element)

        var lists = Change.allCases.filter(changes.contains).map { change in
            ordered.compactMap { place -> (Change, [Step])? in
                guard applies(change, to: place.types, isEmpty: place.isEmpty, steps: place.steps) else { return nil }
                return (change, place.steps)
            }[...]
        }
        var found: [BreakCase] = []
        while lists.contains(where: { !$0.isEmpty }) {
            for list in lists.indices {
                guard let (change, steps) = lists[list].popFirst() else { continue }
                let new = BreakCase(id: found.count, change: change, steps: steps)
                if let field, !new.path.localizedCaseInsensitiveContains(field) { continue }
                found.append(new)
            }
        }
        return found
    }

    private static func applies(_ change: Change, to types: Set<APIShape.ValueType>, isEmpty: Bool, steps: [Step]) -> Bool {
        let known = types.subtracting([.null])
        return switch change {
        case .null: !known.isEmpty
        // A list without its items is the list's own empty case.
        case .missing: steps.last != .items
        case .empty: !isEmpty && !known.isDisjoint(with: [.string, .array, .object])
        case .long, .unknown: known.contains(.string)
        case .negative: known.contains(.number)
        case .type: !known.isEmpty
        }
    }

    // MARK: - Making the response

    /// `value` with this change in it, as JSON. Nothing at all when the whole body is missing.
    func body(from value: JSONValue) -> Data {
        guard let changed = applied(to: value, steps[...]) else { return Data() }
        return Data(changed.text.utf8)
    }

    private func applied(to value: JSONValue, _ steps: ArraySlice<Step>) -> JSONValue? {
        guard let step = steps.first else { return replacement(for: value) }
        switch (step, value) {
        case (.key(let name), .object(var members)):
            guard let member = members[name] else { return value }
            members[name] = applied(to: member, steps.dropFirst())
            return .object(members)
        case (.items, .array(let items)):
            return .array(items.compactMap { applied(to: $0, steps.dropFirst()) })
        default:
            return value
        }
    }

    /// Nil leaves the value out.
    private func replacement(for value: JSONValue) -> JSONValue? {
        switch (change, value) {
        case (.missing, _): nil
        case (.null, _): .null
        case (.empty, .string): .string("")
        case (.empty, .array): .array([])
        case (.empty, .object): .object([:])
        case (.long, .string): .string(Self.longText)
        case (.unknown, .string): .string(Self.unknownText)
        case (.negative, .number): .number(-1)
        case (.type, .string), (.type, .bool): .number(7)
        case (.type, .number): .string("seven")
        case (.type, .array): .object([:])
        case (.type, .object): .array([])
        default: value
        }
    }

    /// Such as "Leave out $.price". `localize` translates its English formats.
    func message(_ localize: (String) -> String) -> String {
        let format = switch change {
        case .null: "Set %@ to null"
        case .missing: steps.isEmpty ? "Send no body" : "Leave out %@"
        case .empty: "Empty %@"
        case .long: "Put a long text in %@"
        case .negative: "Set %@ to -1"
        case .unknown: "Put an unknown value in %@"
        case .type: "Give %@ the wrong type"
        }
        return String(format: localize(format), steps.isEmpty ? localize("the whole body") : path)
    }
}

private extension JSONValue {
    var isEmpty: Bool {
        switch self {
        case .object(let members): members.isEmpty
        case .array(let items): items.isEmpty
        case .string(let text): text.isEmpty
        default: false
        }
    }
}
