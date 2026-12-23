import Foundation

/// Where the responses of one app differ from an OpenAPI spec.
struct SpecCheck: Sendable {

    enum Kind: String, Encodable, CaseIterable, Sendable {
        case type
        case null
        case missing
        case value
        case status
        case endpoint
        case extra

        /// Whether an app built from the spec can fail on it.
        var canBreak: Bool { self != .extra }
    }

    struct Mismatch: Encodable, Hashable, Sendable {
        let kind: Kind
        /// Such as `$.items[].price`. Empty for a status or an endpoint.
        var path = ""
        /// The spec's schema that describes the field, where a fix belongs.
        var schema: String?
        /// What the spec says.
        var expected: String?
        /// What the server sent.
        var actual: String?
    }

    struct Finding: Encodable, Sendable {
        let endpoint: RunComparison.Endpoint
        let mismatch: Mismatch
        /// How many responses had it.
        var count: Int
        var ids: [String]
    }

    /// What one response showed.
    struct Result: Sendable {
        let endpoint: RunComparison.Endpoint
        let isChecked: Bool
        let mismatches: [Mismatch]
    }

    /// By endpoint, the ones that can break an app first.
    let findings: [Finding]
    /// Requests to the spec's servers.
    let requests: Int
    /// Responses whose body was compared with a schema.
    let checked: Int

    /// How many fields the spec does not have.
    var extraFields: Int { findings.count { !$0.mismatch.kind.canBreak } }

    static let maxIds = 20
    static let maxBodyBytes = 5 * 1_048_576

    init(_ calls: [RunComparison.Call], spec: OpenAPISpec) {
        self.init(calls.compactMap { call in Self.result(call.info, spec: spec).map { (call.id, $0) } })
    }

    init(_ results: [(id: String, result: Result)]) {
        var order: [RunComparison.Endpoint] = []
        var byEndpoint: [RunComparison.Endpoint: [Mismatch: Finding]] = [:]
        for (id, result) in results {
            if byEndpoint[result.endpoint] == nil {
                byEndpoint[result.endpoint] = [:]
                order.append(result.endpoint)
            }
            for mismatch in result.mismatches {
                var finding = byEndpoint[result.endpoint]?[mismatch] ?? Finding(endpoint: result.endpoint, mismatch: mismatch, count: 0, ids: [])
                finding.count += 1
                if finding.ids.count < Self.maxIds { finding.ids.append(id) }
                byEndpoint[result.endpoint]?[mismatch] = finding
            }
        }
        let rank = Dictionary(uniqueKeysWithValues: Kind.allCases.enumerated().map { ($1, $0) })
        let groups = order.map { endpoint in
            (byEndpoint[endpoint] ?? [:]).values.sorted {
                (rank[$0.mismatch.kind] ?? 0, $0.mismatch.path, $0.mismatch.actual ?? "")
                    < (rank[$1.mismatch.kind] ?? 0, $1.mismatch.path, $1.mismatch.actual ?? "")
            }
        }
        let canBreak = groups.filter { $0.contains { $0.mismatch.kind.canBreak } }
        let others = groups.filter { !$0.contains { $0.mismatch.kind.canBreak } }
        findings = (canBreak + others).flatMap { $0 }
        requests = results.count
        checked = results.count(where: \.result.isChecked)
    }

    /// Nil when the request does not concern the spec or the server did not answer it.
    static func result(_ info: SnagRequestInfo, spec: OpenAPISpec) -> Result? {
        guard !info.isSimulated, let url = info.url, let method = info.requestMethod?.rawValue, method != "OPTIONS", method != "HEAD",
              let status = info.statusCode.flatMap({ Int($0) }), info.endDate != nil else { return nil }
        let seen = RunComparison.Endpoint(info)
        switch spec.match(method: method, url: url) {
        case .otherServer: return nil
        case .undocumented:
            return Result(endpoint: seen, isChecked: false, mismatches: [Mismatch(kind: .endpoint)])
        case .operation(let operation, let path):
            let endpoint = RunComparison.Endpoint(method: method, server: seen.server, path: path, operation: nil)
            guard let response = operation.responses["\(status)"] ?? operation.responses["\(status / 100)XX"]
                    ?? operation.responses["\(status / 100)xx"] ?? operation.responses["default"] else {
                // Specs seldom list server errors, and a 304 has no body.
                let isExpected = status >= 500 || status == 304
                let listed = operation.responses.keys.sorted().joined(separator: ", ")
                return Result(endpoint: endpoint, isChecked: false, mismatches: isExpected ? [] : [
                    Mismatch(kind: .status, expected: listed, actual: "\(status)")])
            }
            guard let schema = schema(of: spec.resolve(response), contentType: info.responseContentType),
                  !info.isResponseBodyIncomplete, info.responseDataByteCount <= maxBodyBytes,
                  let body = info.responseData.flatMap({ Data(base64Encoded: $0) }), let value = JSONValue(data: body) else {
                return Result(endpoint: endpoint, isChecked: false, mismatches: [])
            }
            var validator = SchemaValidator(spec: spec)
            validator.check(value, schema, at: "$")
            return Result(endpoint: endpoint, isChecked: true, mismatches: validator.mismatches)
        }
    }

    private static func schema(of response: JSONValue, contentType: String?) -> JSONValue? {
        guard case .object(let fields) = response, case .object(let content)? = fields["content"] else { return nil }
        let type = contentType?.lowercased().split(separator: ";").first.map(String.init) ?? ""
        guard type.contains("json") else { return nil }
        let media = content[type] ?? content.sorted { $0.key < $1.key }.first { $0.key.lowercased().contains("json") }?.value ?? content["*/*"]
        guard case .object(let media)? = media else { return nil }
        return media["schema"]
    }
}

/// Compares a JSON value with a schema: types, nulls, required fields, listed values and unknown fields.
struct SchemaValidator {

    private struct Place: Hashable {
        let kind: SpecCheck.Kind
        let path: String
    }

    let spec: OpenAPISpec
    private(set) var mismatches: [SpecCheck.Mismatch] = []
    private var found = Set<Place>()

    /// A schema nested deeper than this refers to itself.
    private static let maxDepth = 64

    init(spec: OpenAPISpec) { self.spec = spec }

    mutating func check(_ value: JSONValue, _ schema: JSONValue, at path: String, in name: String? = nil) {
        check(value, schema, at: path, in: name, depth: 0, findsExtra: true)
    }

    private mutating func add(_ mismatch: SpecCheck.Mismatch) {
        if found.insert(Place(kind: mismatch.kind, path: mismatch.path)).inserted { mismatches.append(mismatch) }
    }

    /// `depth` counts schemas entered without moving to a member of the value.
    private mutating func check(
        _ value: JSONValue, _ schema: JSONValue, at path: String, in name: String?, depth: Int, findsExtra: Bool
    ) {
        guard depth < Self.maxDepth, case .object(let fields) = spec.resolve(schema) else { return }
        let owner = Self.name(of: schema) ?? name
        if value == .null {
            if !allowsNull(schema) { add(.init(kind: .null, path: path, schema: name ?? owner, expected: Self.type(of: fields), actual: "null")) }
            return
        }
        for keyword in ["oneOf", "anyOf"] {
            guard case .array(let options)? = fields[keyword], !options.isEmpty else { continue }
            let fits = options.contains { option in
                var trial = SchemaValidator(spec: spec)
                trial.check(value, option, at: path, in: owner, depth: depth + 1, findsExtra: false)
                return trial.mismatches.isEmpty
            }
            if !fits { add(.init(kind: .type, path: path, schema: owner, expected: keyword, actual: value.shapeType.rawValue)) }
        }
        if case .array(let parts)? = fields["allOf"] {
            for part in parts { check(value, part, at: path, in: owner, depth: depth + 1, findsExtra: false) }
        }
        let types = Self.types(of: fields)
        guard types.isEmpty || types.contains(where: { Self.fits(value, $0) }) else {
            let actual = types.contains("integer") && value.shapeType == .number ? value.text : value.shapeType.rawValue
            add(.init(kind: .type, path: path, schema: name ?? owner, expected: types.joined(separator: " or "), actual: actual))
            return
        }
        if case .array(let allowed)? = fields["enum"], !allowed.contains(where: { $0 == value || ($0.plainText != nil && $0.plainText == value.plainText) }) {
            let listed = allowed.compactMap(\.plainText).joined(separator: ", ")
            add(.init(kind: .value, path: path, schema: name ?? owner, expected: listed, actual: String((value.plainText ?? value.shapeType.rawValue).prefix(60))))
        }
        switch value {
        case .object(let object): checkMembers(object, fields, schema, at: path, in: owner, findsExtra: findsExtra)
        case .array(let items):
            guard let itemSchema = fields["items"] else { return }
            for item in items { check(item, itemSchema, at: path + "[]", in: owner, depth: 0, findsExtra: true) }
        default: break
        }
    }

    private mutating func checkMembers(
        _ object: [String: JSONValue], _ fields: [String: JSONValue], _ schema: JSONValue, at path: String, in owner: String?, findsExtra: Bool
    ) {
        var properties: [String: JSONValue] = [:]
        if case .object(let declared)? = fields["properties"] { properties = declared }
        if case .array(let required)? = fields["required"] {
            for case .string(let key) in required where object[key] == nil && !isWriteOnly(properties[key]) {
                let type = properties[key].flatMap { schema in
                    if case .object(let member) = spec.resolve(schema) { Self.type(of: member) } else { nil }
                }
                add(.init(kind: .missing, path: path + "." + key, schema: owner, expected: type, actual: nil))
            }
        }
        for (key, member) in object.sorted(by: { $0.key < $1.key }) {
            if let property = properties[key] {
                check(member, property, at: path + "." + key, in: owner, depth: 0, findsExtra: true)
            } else if case .object(let other)? = fields["additionalProperties"], !other.isEmpty {
                check(member, .object(other), at: path + ".{key}", in: owner, depth: 0, findsExtra: true)
            }
        }
        guard findsExtra, let known = knownProperties(schema, depth: 0), !known.isEmpty else { return }
        for (key, member) in object.sorted(by: { $0.key < $1.key }) where !known.contains(key) {
            add(.init(kind: .extra, path: path + "." + key, schema: owner, expected: nil, actual: member.shapeType.rawValue))
        }
    }

    /// Nil when the schema leaves open which fields there are.
    private func knownProperties(_ schema: JSONValue, depth: Int) -> Set<String>? {
        guard depth < Self.maxDepth, case .object(let fields) = spec.resolve(schema) else { return nil }
        guard fields["oneOf"] == nil, fields["anyOf"] == nil, fields["patternProperties"] == nil else { return nil }
        if let other = fields["additionalProperties"], other != .bool(false) { return nil }
        var names = Set<String>()
        if case .object(let properties)? = fields["properties"] { names.formUnion(properties.keys) }
        if case .array(let parts)? = fields["allOf"] {
            for part in parts {
                guard let more = knownProperties(part, depth: depth + 1) else { return nil }
                names.formUnion(more)
            }
        }
        return names
    }

    /// `nullable` counts next to `$ref` and `allOf` too, since that is how specs are written.
    private func allowsNull(_ schema: JSONValue, depth: Int = 0) -> Bool {
        guard depth < Self.maxDepth, case .object(let own) = schema, case .object(let fields) = spec.resolve(schema) else { return true }
        if own["nullable"] == .bool(true) || fields["nullable"] == .bool(true) { return true }
        if case .array(let types)? = fields["type"] { return types.contains(.string("null")) }
        if let type = fields["type"] { return type == .string("null") }
        if case .array(let allowed)? = fields["enum"] { return allowed.contains(.null) }
        for keyword in ["oneOf", "anyOf"] {
            if case .array(let options)? = fields[keyword] { return options.contains { allowsNull($0, depth: depth + 1) } }
        }
        if case .array(let parts)? = fields["allOf"] { return parts.allSatisfy { allowsNull($0, depth: depth + 1) } }
        return fields["properties"] == nil && fields["items"] == nil
    }

    private func isWriteOnly(_ schema: JSONValue?) -> Bool {
        guard let schema, case .object(let fields) = spec.resolve(schema) else { return false }
        return fields["writeOnly"] == .bool(true)
    }

    // MARK: - Types

    private static let knownTypes: Set<String> = ["string", "number", "integer", "boolean", "object", "array", "null"]

    /// Empty when the schema allows any type.
    private static func types(of fields: [String: JSONValue]) -> [String] {
        switch fields["type"] {
        case .string(let type)?: knownTypes.contains(type) ? [type] : []
        case .array(let types)?: types.compactMap(\.plainText).filter(knownTypes.contains)
        default: fields["properties"] == nil ? [] : ["object"]
        }
    }

    private static func type(of fields: [String: JSONValue]) -> String? {
        let types = types(of: fields)
        if !types.isEmpty { return types.joined(separator: " or ") }
        return fields["allOf"] == nil ? nil : "object"
    }

    private static func fits(_ value: JSONValue, _ type: String) -> Bool {
        switch (value, type) {
        case (.object, "object"), (.array, "array"), (.string, "string"), (.bool, "boolean"), (.null, "null"), (.number, "number"): true
        case (.number(let number), "integer"): number.doubleValue.rounded() == number.doubleValue
        default: false
        }
    }

    private static func name(of schema: JSONValue) -> String? {
        guard case .object(let fields) = schema, case .string(let ref)? = fields["$ref"], ref.contains("/schemas/") else { return nil }
        return ref.split(separator: "/").last.map(String.init)
    }
}
