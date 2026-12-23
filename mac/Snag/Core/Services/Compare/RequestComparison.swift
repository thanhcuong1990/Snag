import Foundation

/// What differs between two captured requests, A and B.
/// Values compare as captured. `rules` masks secrets in what is reported, so a changed token
/// still counts as a difference.
struct RequestComparison: Encodable, Equatable, Sendable {

    enum Kind: String, Encodable, Sendable {
        case changed
        case onlyInA = "only_in_a"
        case onlyInB = "only_in_b"
    }

    struct Difference: Encodable, Equatable, Sendable {
        let kind: Kind
        /// A field, header or parameter name, a JSON path such as `$.items[0].id`, or `line 12`.
        let path: String
        let a: String?
        let b: String?

        /// The values differ, but masking makes them look the same.
        nonisolated var isHidden: Bool { kind == .changed && a == b }
    }

    enum Part: String, Encodable, CaseIterable, Sendable {
        case summary, query, requestHeaders, requestBody, responseHeaders, responseBody
    }

    enum State: String, Encodable, Sendable {
        case same, different
        /// Neither request has this part.
        case absent
    }

    struct Section: Encodable, Equatable, Sendable {
        let part: Part
        let state: State
        let differences: [Difference]
        /// Differences left out because the section reached the limit.
        let omitted: Int
    }

    let sections: [Section]

    nonisolated var isIdentical: Bool { sections.allSatisfy { $0.state != .different } }

    nonisolated static let defaultLimit = 200
    /// Longer values are cut to the text around their first difference.
    nonisolated static let maxValueCharacters = 400

    /// `rules` nil reports values as captured. `limit` caps the differences in each section.
    nonisolated init(
        a: SnagRequestInfo, b: SnagRequestInfo, rules: SecretRules?, limit: Int = defaultLimit,
        parts: [Part] = Part.allCases
    ) {
        let differ = Differ(rules: rules)
        sections = parts.map { part in
            let found: [Difference]?
            switch part {
            case .summary: found = differ.summary(a, b)
            case .query: found = differ.query(a.url, b.url)
            case .requestHeaders: found = differ.headers(a.requestHeaders, b.requestHeaders)
            case .responseHeaders: found = differ.headers(a.responseHeaders, b.responseHeaders)
            case .requestBody:
                found = differ.bodies(a.requestBody, b.requestBody, types: (a.requestContentType, b.requestContentType))
            case .responseBody:
                found = differ.bodies(a.responseData, b.responseData, types: (a.responseContentType, b.responseContentType))
            }
            let all = found ?? []
            return Section(
                part: part,
                state: found == nil ? .absent : (all.isEmpty ? .same : .different),
                differences: Array(all.prefix(limit)),
                omitted: max(0, all.count - limit))
        }
    }
}

// MARK: - Differ

/// Each method returns nil when neither side has the part.
private struct Differ: Sendable {

    let rules: SecretRules?

    private typealias Difference = RequestComparison.Difference

    nonisolated func summary(_ a: SnagRequestInfo, _ b: SnagRequestInfo) -> [RequestComparison.Difference] {
        let left = Address(a.url), right = Address(b.url)
        return [
            difference("method", a.requestMethod?.rawValue, b.requestMethod?.rawValue),
            difference("server", left.server, right.server) { url in rules.map { SecretMasking.maskURL(url, rules: $0) } ?? url },
            difference("path", left.path, right.path),
            difference("status", status(a), status(b)),
            difference("error", a.error, b.error) { text in rules.map { SecretMasking.maskText(text, rules: $0) } ?? text },
        ].compactMap { $0 }
    }

    private nonisolated func status(_ info: SnagRequestInfo) -> String {
        info.isAwaitingResponse ? "no response" : info.statusCode ?? "no response"
    }

    nonisolated func query(_ a: String?, _ b: String?) -> [RequestComparison.Difference]? {
        fields(Address(a).query, Address(b).query)
    }

    nonisolated func headers(_ a: [String: String]?, _ b: [String: String]?) -> [RequestComparison.Difference]? {
        let left = byLowercasedName(a), right = byLowercasedName(b)
        guard !left.isEmpty || !right.isEmpty else { return nil }
        return Set(left.keys).union(right.keys).sorted().compactMap { key in
            let name = left[key]?.name ?? right[key]?.name ?? key
            return difference(name, left[key]?.value, right[key]?.value) { value in
                rules.map { SecretMasking.maskHeader(name: name, value: value, rules: $0) } ?? value
            }
        }
    }

    private nonisolated func byLowercasedName(_ headers: [String: String]?) -> [String: (name: String, value: String)] {
        (headers ?? [:]).reduce(into: [:]) { $0[$1.key.lowercased()] = ($1.key, $1.value) }
    }

    // MARK: Bodies

    nonisolated func bodies(_ a: String?, _ b: String?, types: (String?, String?)) -> [RequestComparison.Difference]? {
        let left = Body(base64: a, contentType: types.0), right = Body(base64: b, contentType: types.1)
        switch (left, right) {
        case (.empty, .empty): return nil
        case let (.json(left), .json(right)): return json(left, right)
        case let (.form(left), .form(right)): return fields(left, right) ?? []
        case let (.binary(left), .binary(right)):
            return left == right ? [] : [Difference(
                kind: .changed, path: "body", a: "binary, \(left.count) bytes", b: "binary, \(right.count) bytes")]
        default:
            if let left = left.text, let right = right.text { return lines(left, right) }
            return [difference("body", whole(left), whole(right))].compactMap { $0 }
        }
    }

    private nonisolated func whole(_ body: Body) -> String? {
        switch body {
        case .empty: nil
        case .binary(let data): "binary, \(data.count) bytes"
        case .json(let value): masked(value, under: nil)
        case .form(let pairs):
            pairs.map { $0.name + "=" + masked($0.value, named: $0.name) }.joined(separator: "&")
        case .plain(let text): rules.map { SecretMasking.maskText(text, rules: $0) } ?? text
        }
    }

    private nonisolated func lines(_ a: String, _ b: String) -> [RequestComparison.Difference] {
        let mask = { (line: String) in rules.map { SecretMasking.maskText(line, rules: $0) } ?? line }
        return aligned(a.components(separatedBy: .newlines), b.components(separatedBy: .newlines)).compactMap { pair in
            difference("line \(pair.index + 1)", pair.a, pair.b, mask: mask)
        }
    }

    private nonisolated func fields(
        _ a: [(name: String, value: String)], _ b: [(name: String, value: String)]
    ) -> [RequestComparison.Difference]? {
        guard !a.isEmpty || !b.isEmpty else { return nil }
        let left = Dictionary(grouping: a, by: \.name), right = Dictionary(grouping: b, by: \.name)
        return Set(left.keys).union(right.keys).sorted().flatMap { name in
            aligned((left[name] ?? []).map(\.value), (right[name] ?? []).map(\.value)).compactMap { pair in
                difference(name, pair.a, pair.b) { masked($0, named: name) }
            }
        }
    }

    // MARK: JSON

    private nonisolated func json(_ a: JSONValue, _ b: JSONValue) -> [RequestComparison.Difference] {
        var found: [Difference] = []
        walk(a, b, path: "$", key: nil, into: &found)
        return found
    }

    private nonisolated func walk(
        _ a: JSONValue?, _ b: JSONValue?, path: String, key: String?, into found: inout [RequestComparison.Difference]
    ) {
        guard a != b else { return }
        switch (a, b) {
        case let (.object(left)?, .object(right)?):
            for name in Set(left.keys).union(right.keys).sorted() {
                walk(left[name], right[name], path: path + Self.member(name), key: name, into: &found)
            }
        case let (.array(left)?, .array(right)?):
            for pair in aligned(left, right) {
                walk(pair.a, pair.b, path: "\(path)[\(pair.index)]", key: key, into: &found)
            }
        default:
            let kind: RequestComparison.Kind = a == nil ? .onlyInB : (b == nil ? .onlyInA : .changed)
            let (left, right) = Self.clipped(a.map { masked($0, under: key) }, b.map { masked($0, under: key) })
            found.append(Difference(kind: kind, path: path, a: left, b: right))
        }
    }

    private nonisolated static func member(_ name: String) -> String {
        let plain = !name.isEmpty && name.unicodeScalars.allSatisfy { $0 == "_" || CharacterSet.alphanumerics.contains($0) }
        return plain ? "." + name : "[" + JSONValue.quoted(name) + "]"
    }

    // MARK: Values

    private nonisolated func masked(_ value: String, named name: String) -> String {
        guard let rules, rules.isSecret(name) else { return value }
        return SecretMasking.maskValue(value)
    }

    private nonisolated func masked(_ value: JSONValue, under key: String?) -> String {
        guard let rules else { return value.text }
        guard let key, rules.isSecret(key) else { return SecretMasking.maskJSON(value.text, rules: rules) }
        switch value {
        case .string(let text): return JSONValue.quoted(SecretMasking.maskValue(text))
        case .null, .bool: return value.text
        case .number, .object, .array: return JSONValue.quoted(SecretMasking.dots)
        }
    }

    private nonisolated func difference(
        _ path: String, _ a: String?, _ b: String?, mask: (String) -> String = { $0 }
    ) -> RequestComparison.Difference? {
        guard a != b else { return nil }
        let kind: RequestComparison.Kind = a == nil ? .onlyInB : (b == nil ? .onlyInA : .changed)
        let (left, right) = Self.clipped(a.map(mask), b.map(mask))
        return Difference(kind: kind, path: path, a: left, b: right)
    }

    /// Cuts long values to a window that starts just before their first difference.
    private nonisolated static func clipped(_ a: String?, _ b: String?) -> (String?, String?) {
        let limit = RequestComparison.maxValueCharacters
        guard (a?.count ?? 0) > limit || (b?.count ?? 0) > limit else { return (a, b) }
        var start = 0
        if let a, let b {
            start = max(0, zip(a, b).prefix { $0 == $1 }.count - 40)
        }
        func clip(_ text: String) -> String {
            let window = text.dropFirst(start).prefix(limit)
            let rest = text.count - start - window.count
            return (start > 0 ? "…" : "") + window + (rest > 0 ? "… (\(text.count) characters)" : "")
        }
        return (a.map(clip), b.map(clip))
    }

    /// Pairs items by position after skipping the equal ones at both ends,
    /// so one inserted item does not make every later item differ.
    private nonisolated func aligned<Item: Equatable>(_ a: [Item], _ b: [Item]) -> [(index: Int, a: Item?, b: Item?)] {
        let start = zip(a, b).prefix { $0 == $1 }.count
        let tail = zip(a.dropFirst(start).reversed(), b.dropFirst(start).reversed()).prefix { $0 == $1 }.count
        let left = a[start..<(a.count - tail)], right = b[start..<(b.count - tail)]
        return (start..<(start + max(left.count, right.count))).map { index in
            (index, left.indices.contains(index) ? left[index] : nil, right.indices.contains(index) ? right[index] : nil)
        }
    }
}

// MARK: - Parsed parts

/// A URL split into what the summary and query sections compare.
private struct Address {
    let server: String?
    let path: String?
    let query: [(name: String, value: String)]

    nonisolated init(_ url: String?) {
        guard let url, let components = URLComponents(string: url) else {
            server = url
            path = nil
            query = []
            return
        }
        var origin = components
        origin.percentEncodedPath = ""
        origin.percentEncodedQuery = nil
        origin.percentEncodedFragment = nil
        server = origin.string
        path = components.percentEncodedPath
        query = FormPairs.parse(components.percentEncodedQuery ?? "")
    }
}

private enum FormPairs {
    nonisolated static func parse(_ text: String) -> [(name: String, value: String)] {
        text.split(separator: "&").map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(decode)
            return (parts[0], parts.count > 1 ? parts[1] : "")
        }
    }

    private nonisolated static func decode(_ text: Substring) -> String {
        let spaced = text.replacingOccurrences(of: "+", with: " ")
        return spaced.removingPercentEncoding ?? spaced
    }
}

private enum Body {
    case empty
    case json(JSONValue)
    case form([(name: String, value: String)])
    case plain(String)
    case binary(Data)

    nonisolated init(base64: String?, contentType: String?) {
        guard let base64, !base64.isEmpty else { self = .empty; return }
        guard let data = Data(base64Encoded: base64) else { self = .plain(base64); return }
        guard let text = String(data: data, encoding: .utf8) else { self = .binary(data); return }
        if contentType?.lowercased().contains("x-www-form-urlencoded") == true,
           text.first.map({ $0 != "{" && $0 != "[" }) == true {
            self = .form(FormPairs.parse(text))
        } else if let value = JSONValue(data: data) {
            self = .json(value)
        } else {
            self = .plain(text)
        }
    }

    /// The body as lines to compare when the two sides are not the same structured kind.
    nonisolated var text: String? {
        if case .plain(let text) = self { return text }
        return nil
    }
}
