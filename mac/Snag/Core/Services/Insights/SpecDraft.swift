import Foundation

/// An OpenAPI 3 file for the endpoints an app called, written from what was sent and received. It holds names and types, no values.
struct SpecDraft: Sendable {

    struct Endpoint: Encodable, Hashable, Sendable {
        let method: String
        let path: String
        /// How many requests it was drafted from.
        let requests: Int
    }

    let endpoints: [Endpoint]
    /// GraphQL requests, which OpenAPI cannot describe.
    let graphQL: Int
    let yaml: String

    /// A field is required when this many objects all had it.
    static let minimumObjects = 5
    static let maxBodyBytes = SpecCheck.maxBodyBytes

    /// With `spec`, drafts only the endpoints that its servers have and the spec does not.
    init(_ calls: [RunComparison.Call], title: String, missingFrom spec: OpenAPISpec? = nil) {
        var operations: [String: [String: DraftedOperation]] = [:]
        var graphQL = 0
        let filter = RunFilter()
        for info in calls.map(\.info) {
            guard filter.includes(info), !info.isSimulated, info.endDate != nil, let status = info.statusCode.flatMap({ Int($0) }), (200..<600).contains(status),
                  let method = info.requestMethod?.rawValue, !["OPTIONS", "HEAD", "CONNECT"].contains(method),
                  let url = info.url.flatMap({ URLComponents(string: $0) }), let host = url.host?.lowercased(), let scheme = url.scheme else { continue }
            var parts = url.percentEncodedPath.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
            guard parts.last?.lowercased() != "graphql" else { graphQL += 1; continue }
            var server = "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "")
            if let spec {
                guard let base = spec.basePath(ofMissing: method, url: info.url ?? "") else { continue }
                parts.removeFirst(base.count)
                server += base.map { "/" + $0 }.joined()
            }
            let path = Self.template(parts)
            operations[path.text, default: [:]][method, default: DraftedOperation(path: path)]
                .add(info, status: status, server: server, segments: parts, query: url.queryItems ?? [])
        }
        self.graphQL = graphQL
        let paths = operations.sorted { $0.key < $1.key }.map { ($0.key, $0.value.sorted { $0.key < $1.key }) }
        endpoints = paths.flatMap { path, methods in methods.map { Endpoint(method: $0.key, path: path, requests: $0.value.requests) } }
        yaml = endpoints.isEmpty ? "" : Self.document(paths, title: title).text
    }

    // MARK: - Paths

    struct Template: Sendable {
        let text: String
        /// By position in the path.
        let parameters: [(index: Int, name: String)]
    }

    /// `/users/7/orders/9` is `/users/{userId}/orders/{orderId}`, and a single id is `{id}`.
    static func template(_ parts: [String]) -> Template {
        let ids = parts.indices.filter { isIdentifier(parts[$0]) }
        var used = Set<String>()
        var names: [Int: String] = [:]
        for index in ids {
            let before = index > 0 && !ids.contains(index - 1) ? camelCase(singular(parts[index - 1])) : ""
            var name = ids.count == 1 || before.isEmpty ? "id" : before + "Id"
            if !used.insert(name).inserted {
                name = (2...).lazy.map { "\(name)\($0)" }.first { !used.contains($0) } ?? name
                used.insert(name)
            }
            names[index] = name
        }
        let text = "/" + parts.indices.map { index in names[index].map { "{\($0)}" } ?? encoded(parts[index]) }.joined(separator: "/")
        return Template(text: text, parameters: ids.compactMap { index in names[index].map { (index, $0) } })
    }

    /// Numbers, UUIDs, and long parts that mix letters with digits, such as `64f1c0ffee12ab34cd56ef78`.
    static func isIdentifier(_ part: String) -> Bool {
        if EndpointHistory.isIdentifier(part[...]) { return true }
        guard part.count >= 16, part.contains(where: \.isNumber), part.contains(where: \.isLetter) else { return false }
        // Words joined by dashes are a readable name, which can end in a number.
        return !part.split(whereSeparator: { $0 == "-" || $0 == "_" }).contains { word in word.count > 3 && word.allSatisfy(\.isLetter) }
    }

    /// Braces would read as a parameter.
    private static func encoded(_ part: String) -> String {
        part.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/{}"))) ?? part
    }

    private static func singular(_ word: String) -> String {
        if word.hasSuffix("ies"), word.count > 4 { return word.dropLast(3) + "y" }
        return word.hasSuffix("s") && !word.hasSuffix("ss") && word.count > 2 ? String(word.dropLast()) : word
    }

    private static func camelCase(_ text: String) -> String {
        let words = text.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        guard let first = words.first else { return "" }
        return first.prefix(1).lowercased() + first.dropFirst() + words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    // MARK: - Document

    private static func document(_ paths: [(String, [(key: String, value: DraftedOperation)])], title: String) -> YAMLText {
        let servers = Set(paths.flatMap { $0.1.flatMap(\.value.servers) }).sorted()
        var schemes: [(String, YAMLText)] = []
        let auths = Set(paths.flatMap { $0.1.flatMap(\.value.auths) })
        if auths.contains(.bearer) { schemes.append((DraftedOperation.Auth.bearer.rawValue, .map([("type", "http"), ("scheme", "bearer")]))) }
        if auths.contains(.basic) { schemes.append((DraftedOperation.Auth.basic.rawValue, .map([("type", "http"), ("scheme", "basic")]))) }

        var used = Set<String>()
        let items = paths.map { path, methods -> (String, YAMLText) in
            var fields: [(String, YAMLText)] = []
            if servers.count > 1 {
                fields.append(("servers", serverList(Set(methods.flatMap(\.value.servers)).sorted())))
            }
            for (method, operation) in methods {
                var id = camelCase(method.lowercased() + " " + path.replacing("{", with: "by ").replacing("/", with: " "))
                if !used.insert(id).inserted {
                    id = (2...).lazy.map { "\(id)\($0)" }.first { !used.contains($0) } ?? id
                    used.insert(id)
                }
                fields.append((method.lowercased(), operation.yaml(id: id)))
            }
            return (path, .map(fields))
        }
        var root: [(String, YAMLText)] = [
            ("openapi", "3.0.3"),
            ("info", .map([
                ("title", .string(title)), ("version", .string("0.1.0")),
                ("description", .string("Drafted by Snag from what an app sent and received. Review it: it lists only what was seen, and a field is required when at least \(minimumObjects) objects all had it.")),
            ])),
            ("servers", serverList(servers)),
            ("paths", .map(items)),
        ]
        if !schemes.isEmpty { root.append(("components", .map([("securitySchemes", .map(schemes))]))) }
        return .map(root)
    }

    private static func serverList(_ urls: [String]) -> YAMLText { .list(urls.map { .map([("url", .string($0))]) }) }
}

// MARK: - Operation

private struct DraftedOperation: Sendable {

    enum Auth: String, Sendable {
        case bearer = "bearerAuth", basic = "basicAuth"
    }

    /// The bodies of one content type.
    struct Content: Sendable {
        var json: ValueShape?
        var form: ValueShape?
    }

    struct Response: Sendable {
        var count = 0
        var contents: [String: Content] = [:]
    }

    let path: SpecDraft.Template
    private(set) var servers = Set<String>()
    private(set) var requests = 0
    private(set) var auths = Set<Auth>()
    private var authorized = 0
    private var parameters: [ValueShape]
    private var query: [String: (count: Int, isList: Bool, shape: ValueShape)] = [:]
    private var withBody = 0
    private var body: [String: Content] = [:]
    private var responses: [Int: Response] = [:]

    init(path: SpecDraft.Template) {
        self.path = path
        parameters = path.parameters.map { _ in ValueShape() }
    }

    mutating func add(_ info: SnagRequestInfo, status: Int, server: String, segments: [String], query items: [URLQueryItem]) {
        servers.insert(server)
        requests += 1
        for (offset, parameter) in path.parameters.enumerated() { parameters[offset].add(text: segments[parameter.index]) }
        for (name, values) in Dictionary(grouping: items, by: \.name) {
            var known = query[name] ?? (0, false, ValueShape())
            known.count += 1
            known.isList = known.isList || values.count > 1
            for value in values { known.shape.add(text: value.value ?? "") }
            query[name] = known
        }
        let authorization = info.requestHeaders?.first { $0.key.caseInsensitiveCompare("authorization") == .orderedSame }?.value.lowercased() ?? ""
        if let auth: Auth = authorization.hasPrefix("bearer ") ? .bearer : authorization.hasPrefix("basic ") ? .basic : nil {
            auths.insert(auth)
            authorized += 1
        }
        if let data = info.requestBodyData, !data.isEmpty {
            withBody += 1
            Self.add(data, type: info.requestContentType, to: &body)
        }
        responses[status, default: Response()].count += 1
        if let data = info.responseBodyData, !data.isEmpty, !info.isResponseBodyIncomplete, status != 204, status != 304 {
            Self.add(data, type: info.responseContentType, to: &responses[status, default: Response()].contents)
        }
    }

    private static func add(_ data: Data, type: String?, to contents: inout [String: Content]) {
        let json = data.count <= SpecDraft.maxBodyBytes ? JSONValue(data: data) : nil
        let named = type?.lowercased().split(separator: ";").first?.trimmingCharacters(in: .whitespaces) ?? ""
        let type = named.contains("/") ? named : json == nil ? "application/octet-stream" : "application/json"
        var content = contents[type] ?? Content()
        if type.contains("json"), let json {
            content.json = content.json ?? ValueShape()
            content.json?.add(json)
        } else if type == "application/x-www-form-urlencoded", data.count <= SpecDraft.maxBodyBytes {
            var form = URLComponents()
            form.percentEncodedQuery = String(data: data, encoding: .utf8)?.replacing("+", with: "%20").filter { $0.isASCII && !$0.isWhitespace }
            content.form = content.form ?? ValueShape()
            content.form?.add(form: form.queryItems ?? [])
        }
        contents[type] = content
    }

    func yaml(id: String) -> YAMLText {
        var fields: [(String, YAMLText)] = [
            ("operationId", .string(id)),
            ("summary", .string(requests == 1 ? "Drafted from 1 request" : "Drafted from \(requests) requests")),
        ]
        if !auths.isEmpty {
            let options = auths.map(\.rawValue).sorted().map { YAMLText.map([($0, .list([]))]) }
            fields.append(("security", .list(authorized < requests ? options + [.map([])] : options)))
        }
        let inPath = zip(path.parameters, parameters).map { parameter, shape in
            YAMLText.map([("name", .string(parameter.name)), ("in", "path"), ("required", "true"), ("schema", shape.yaml)])
        }
        let inQuery = query.sorted { $0.key < $1.key }.map { name, seen -> YAMLText in
            let schema = seen.isList ? YAMLText.map([("type", "array"), ("items", seen.shape.yaml)]) : seen.shape.yaml
            let isRequired = seen.count == requests && requests >= SpecDraft.minimumObjects
            return .map([("name", .string(name)), ("in", "query")] + (isRequired ? [("required", "true")] : []) + [("schema", schema)])
        }
        if !(inPath + inQuery).isEmpty { fields.append(("parameters", .list(inPath + inQuery))) }
        if !body.isEmpty {
            fields.append(("requestBody", .map((withBody == requests ? [("required", "true")] : []) + [("content", Self.yaml(body))])))
        }
        fields.append(("responses", .map(responses.sorted { $0.key < $1.key }.map { status, response in
            var parts: [(String, YAMLText)] = [("description", .string("Seen \(response.count == 1 ? "once" : "\(response.count) times")."))]
            if !response.contents.isEmpty { parts.append(("content", Self.yaml(response.contents))) }
            return ("\(status)", .map(parts))
        })))
        return .map(fields)
    }

    private static func yaml(_ contents: [String: Content]) -> YAMLText {
        .map(contents.sorted { $0.key < $1.key }.map { type, content in
            let isText = type.hasPrefix("text/") || type.contains("json") || type.contains("xml")
            let other = type.hasPrefix("multipart/") ? YAMLText.map([("type", "object")])
                : .map([("type", "string")] + (isText ? [] : [("format", "binary")]))
            return (type, .map([("schema", (content.json ?? content.form)?.yaml ?? other)]))
        })
    }
}

// MARK: - Values

/// The types of the values seen in one place, and of what is inside them.
struct ValueShape: Sendable {

    private enum Format: String, CaseIterable, Sendable {
        case dateTime = "date-time", date, uuid, uri
    }

    private var hasNull = false, hasBool = false, hasInteger = false, hasNumber = false, isLarge = false
    private var strings = 0
    private var formats = Format.allCases
    private var objects = 0
    private var arrays = 0
    /// The object's keys are ids, not field names.
    private var isMap = false
    private var fields: [String: (seen: Int, shape: ValueShape)] = [:]
    /// One element, or none before the first item. An array holds the shape because a struct cannot hold itself.
    private var items: [ValueShape] = []

    mutating func add(_ value: JSONValue) {
        switch value {
        case .null: hasNull = true
        case .bool: hasBool = true
        case .number(let number):
            if CFNumberIsFloatType(number) {
                hasNumber = true
            } else {
                hasInteger = true
                isLarge = isLarge || Int32(exactly: number) == nil
            }
        case .string(let text): add(string: text)
        case .array(let values):
            arrays += 1
            guard !values.isEmpty else { return }
            if items.isEmpty { items.append(ValueShape()) }
            for value in values { items[0].add(value) }
        case .object(let members):
            objects += 1
            if !isMap, members.count > APIShape.maxKeys || members.keys.contains(where: { fields[$0] == nil && SpecDraft.isIdentifier($0) }) { becomeMap() }
            for (key, member) in members {
                // Read and written in place, because copying a large tree for every value is slow.
                fields[isMap ? "" : key, default: (0, ValueShape())].seen += 1
                fields[isMap ? "" : key]?.shape.add(member)
            }
        }
    }

    /// A value from an address or a form, where everything is text.
    mutating func add(text: String) {
        switch text {
        case "true", "false": hasBool = true
        case _ where !text.isEmpty && text.count < 19 && text.allSatisfy({ $0.isASCII && $0.isNumber }) && (text == "0" || !text.hasPrefix("0")):
            hasInteger = true
            isLarge = isLarge || Int32(text) == nil
        default: add(string: text)
        }
    }

    mutating func add(form: [URLQueryItem]) {
        objects += 1
        for (name, values) in Dictionary(grouping: form, by: \.name) {
            fields[name, default: (0, ValueShape())].seen += 1
            for value in values { fields[name]?.shape.add(text: value.value ?? "") }
        }
    }

    private mutating func add(string: String) {
        strings += 1
        if !formats.isEmpty { formats.removeAll { !Self.fits(string, $0) } }
    }

    private static func fits(_ text: String, _ format: Format) -> Bool {
        switch format {
        case .uuid: text.utf8.count == 36 && UUID(uuidString: text) != nil
        case .date: follows(text.utf8, "0000-00-00")
        case .dateTime:
            // Such as 2026-01-02T03:04:05.678+07:00, where the fraction can have any length.
            if text.utf8.last == UInt8(ascii: "Z") {
                follows(text.utf8.prefix(19), "0000-00-00T00:00:00") && isFraction(text.utf8.dropFirst(19).dropLast())
            } else {
                follows(text.utf8.prefix(19), "0000-00-00T00:00:00") && isFraction(text.utf8.dropFirst(19).dropLast(6))
                    && (follows(text.utf8.suffix(6), "+00:00") || follows(text.utf8.suffix(6), "-00:00"))
            }
        case .uri: (text.hasPrefix("https://") || text.hasPrefix("http://")) && URL(string: text, encodingInvalidCharacters: false)?.host() != nil
        }
    }

    /// Whether `text` has a digit wherever `pattern` has 0, and is the same elsewhere.
    private static func follows(_ text: some Collection<UInt8>, _ pattern: StaticString) -> Bool {
        pattern.withUTF8Buffer { pattern in
            text.count == pattern.count && zip(text, pattern).allSatisfy { $1 == UInt8(ascii: "0") ? isDigit($0) : $0 == $1 }
        }
    }

    private static func isFraction(_ text: Substring.UTF8View) -> Bool {
        text.isEmpty || (text.count > 1 && text.first == UInt8(ascii: ".") && text.dropFirst().allSatisfy(isDigit))
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }

    private mutating func becomeMap() {
        isMap = true
        var merged = ValueShape()
        var seen = 0
        for (_, field) in fields {
            merged.merge(field.shape)
            seen += field.seen
        }
        fields = seen == 0 ? [:] : ["": (seen, merged)]
    }

    private mutating func merge(_ other: ValueShape) {
        hasNull = hasNull || other.hasNull
        hasBool = hasBool || other.hasBool
        hasInteger = hasInteger || other.hasInteger
        hasNumber = hasNumber || other.hasNumber
        isLarge = isLarge || other.isLarge
        strings += other.strings
        formats.removeAll { !other.formats.contains($0) }
        arrays += other.arrays
        if let item = other.items.first {
            if items.isEmpty { items = [item] } else { items[0].merge(item) }
        }
        objects += other.objects
        if other.isMap, !isMap { becomeMap() }
        for (key, field) in other.fields {
            fields[isMap ? "" : key, default: (0, ValueShape())].seen += field.seen
            fields[isMap ? "" : key]?.shape.merge(field.shape)
        }
    }

    var yaml: YAMLText {
        var types: [[(String, YAMLText)]] = []
        if objects > 0 { types.append([("type", "object")] + members) }
        if arrays > 0 { types.append([("type", "array"), ("items", items.first?.yaml ?? .map([]))]) }
        if strings > 0 { types.append([("type", "string")] + (formats.first.map { [("format", .string($0.rawValue))] } ?? [])) }
        if hasNumber {
            types.append([("type", "number")])
        } else if hasInteger {
            types.append([("type", "integer")] + (isLarge ? [("format", "int64")] : []))
        }
        if hasBool { types.append([("type", "boolean")]) }
        switch types.count {
        case 0: return .map(hasNull ? [("nullable", "true"), ("description", "Only null was seen.")] : [])
        case 1: return .map(types[0] + (hasNull ? [("nullable", "true")] : []))
        default:
            // “nullable” counts only beside “type”, so each option carries it.
            return .map([("anyOf", .list(types.map { .map($0 + (hasNull ? [("nullable", "true")] : [])) }))])
        }
    }

    private var members: [(String, YAMLText)] {
        if isMap { return [("additionalProperties", fields[""]?.shape.yaml ?? .map([]))] }
        guard !fields.isEmpty else { return [] }
        let names = fields.keys.sorted()
        let required = objects < SpecDraft.minimumObjects ? [] : names.filter { fields[$0]?.seen == objects }
        return (required.isEmpty ? [] : [("required", .list(required.map(YAMLText.string)))])
            + [("properties", .map(names.map { ($0, fields[$0]?.shape.yaml ?? .map([])) }))]
    }
}

// MARK: - YAML

/// A YAML document whose keys keep their order. A literal is written as it is.
indirect enum YAMLText: ExpressibleByStringLiteral, Sendable {
    case raw(String)
    case string(String)
    case list([YAMLText])
    case map([(String, YAMLText)])

    init(stringLiteral value: String) { self = .raw(value) }

    var text: String {
        var out = ""
        write(to: &out, indent: 0)
        return out
    }

    private func write(to out: inout String, indent: Int) {
        let space = String(repeating: "  ", count: indent)
        switch self {
        case .raw(let text): out += text + "\n"
        case .string(let text): out += Self.scalar(text) + "\n"
        case .list(let items):
            for item in items {
                out += space + "- "
                // The first key of a map follows the dash.
                var inner = ""
                item.write(to: &inner, indent: item.isNested ? indent + 1 : 0)
                out += item.isNested ? String(inner.dropFirst((indent + 1) * 2)) : item.isEmpty ? item.emptyText + "\n" : inner
            }
        case .map(let pairs):
            for (key, value) in pairs {
                out += space + Self.scalar(key) + ":"
                if value.isEmpty {
                    out += " " + value.emptyText + "\n"
                } else if value.isNested {
                    out += "\n"
                    value.write(to: &out, indent: indent + 1)
                } else {
                    out += " "
                    value.write(to: &out, indent: 0)
                }
            }
        }
    }

    private var isEmpty: Bool {
        switch self {
        case .list(let items): items.isEmpty
        case .map(let pairs): pairs.isEmpty
        default: false
        }
    }

    private var emptyText: String { if case .list = self { "[]" } else { "{}" } }

    private var isNested: Bool {
        switch self {
        case .list, .map: !isEmpty
        default: false
        }
    }

    /// Quoted unless every YAML reader takes the bare text for this string.
    private static func scalar(_ text: String) -> String {
        let reserved: Set<String> = ["true", "false", "yes", "no", "on", "off", "null", "y", "n"]
        let isPlain = text.wholeMatch(of: /[A-Za-z_\/][A-Za-z0-9_\/.{}$+-]*/) != nil && !reserved.contains(text.lowercased())
        return isPlain ? text : quoted(text)
    }

    private static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\t": result += "\\t"
            // Control characters, and what YAML takes for a line break or a byte order mark.
            case _ where scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value) || [0x2028, 0x2029, 0xFEFF, 0xFFFE, 0xFFFF].contains(scalar.value):
                result += String(format: "\\u%04x", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}
