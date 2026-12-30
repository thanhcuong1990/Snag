import Foundation

/// What two runs of the same flow asked of the server differently, such as the old and the new version of an app.
/// Response bodies are left out: they follow the server's data, not the app.
struct RunComparison: Encodable, Equatable, Sendable {

    struct Call: Sendable {
        let id: String
        let info: SnagRequestInfo
    }

    struct Endpoint: Codable, Hashable, Sendable {
        let method: String
        let server: String
        /// Numeric and UUID parts are written as `{id}`.
        let path: String
        /// The GraphQL operation, because every operation shares one path.
        let operation: String?

        var title: String { path + (operation.map { " \($0)" } ?? "") }
    }

    /// An endpoint the two runs did not call equally often, with the ids of its calls.
    struct Tally: Encodable, Equatable, Sendable {
        let endpoint: Endpoint
        let a: [String]
        let b: [String]
        /// The path the other run called instead, when it differs only in the API version.
        var otherVersion: String?
    }

    struct Item: Encodable, Equatable, Sendable {
        let part: RequestComparison.Part
        let difference: RequestComparison.Difference
    }

    /// The same difference in several calls, listed once.
    struct Repeated: Encodable, Equatable, Sendable {
        let item: Item
        let calls: Int
        /// The first pair of calls it was found in.
        let a: String
        let b: String
    }

    struct Pair: Encodable, Equatable, Sendable {
        let endpoint: Endpoint
        let a: String
        let b: String
        let differences: [Item]
        /// Differences left out because the pair reached the limit.
        let omitted: Int
    }

    let onlyInA: [Tally]
    let onlyInB: [Tally]
    let differentCounts: [Tally]
    let repeated: [Repeated]
    let changed: [Pair]
    /// Pairs with no difference besides the repeated ones.
    let matching: Int
    /// Differences left out because the values change on every run.
    let ignored: Int
    /// Endpoints that took clearly longer in one run, the largest difference first. They do not count as differences.
    let timing: [EndpointTiming]

    var isIdentical: Bool {
        onlyInA.isEmpty && onlyInB.isEmpty && differentCounts.isEmpty && repeated.isEmpty && changed.isEmpty
    }

    static let defaultLimit = 50
    /// A difference in fewer calls than this stays with its calls.
    static let minimumRepeats = 3

    /// `showsIgnored` also reports values that change on every run. `limit` caps the differences of each pair.
    init(
        a: [Call], b: [Call], rules: SecretRules, reveal: Bool = false,
        showsIgnored: Bool = false, limit: Int = defaultLimit
    ) {
        let groups = Self.groups(a, b)
        let noise = RunNoise(a: a, b: b, rules: rules)
        var pairs: [(endpoint: Endpoint, a: Call, b: Call, items: [Item])] = []
        var ignored = 0
        for group in groups {
            guard let endpoint = group.a?.endpoint ?? group.b?.endpoint else { continue }
            for (left, right) in RunPairing.pairs(group.a?.calls ?? [], group.b?.calls ?? [], noise: noise, rules: rules) {
                let found = Self.items(left.info, right.info, parts: Self.parts, rules: reveal ? nil : rules)
                let kept = showsIgnored ? found : found.filter { !noise.isNoise($0) }
                ignored += found.count - kept.count
                pairs.append((endpoint, left, right, kept))
            }
        }

        var counts: [RepeatKey: Int] = [:]
        for pair in pairs { for key in Set(pair.items.map(RepeatKey.init)) { counts[key, default: 0] += 1 } }
        var repeated: [Repeated] = []
        var listed = Set<RepeatKey>()
        var changed: [Pair] = []
        for pair in pairs {
            var own: [Item] = []
            for item in pair.items {
                let key = RepeatKey(item)
                guard let count = counts[key], count >= Self.minimumRepeats else {
                    own.append(item)
                    continue
                }
                if listed.insert(key).inserted {
                    repeated.append(Repeated(item: item, calls: count, a: pair.a.id, b: pair.b.id))
                }
            }
            guard !own.isEmpty else { continue }
            changed.append(Pair(
                endpoint: pair.endpoint, a: pair.a.id, b: pair.b.id,
                differences: Array(own.prefix(limit)), omitted: max(0, own.count - limit)))
        }

        let tallies = groups.compactMap { group in
            (group.a?.endpoint ?? group.b?.endpoint).map {
                Tally(endpoint: $0, a: group.a?.calls.map(\.id) ?? [], b: group.b?.calls.map(\.id) ?? [])
            }
        }
        let missingInB = tallies.filter { $0.b.isEmpty }, missingInA = tallies.filter { $0.a.isEmpty }
        onlyInA = Self.namingOtherVersions(missingInB, among: missingInA)
        onlyInB = Self.namingOtherVersions(missingInA, among: missingInB)
        differentCounts = tallies.filter { !$0.a.isEmpty && !$0.b.isEmpty && $0.a.count != $0.b.count }
        self.repeated = repeated.sorted { $0.calls > $1.calls }
        self.changed = changed
        matching = pairs.count - changed.count
        self.ignored = ignored
        timing = groups.compactMap { group in
            guard let a = group.a, let b = group.b else { return nil }
            return EndpointTiming(a.endpoint, a: a.calls, b: b.calls)
        }.sorted { $0.difference > $1.difference }
    }

    private static func namingOtherVersions(_ rows: [Tally], among others: [Tally]) -> [Tally] {
        func key(_ endpoint: Endpoint) -> [String?] {
            [endpoint.method, endpoint.path.replacing(/\/v\d+(?=\/|$)/, with: "/v"), endpoint.operation]
        }
        let paths = Dictionary(others.map { (key($0.endpoint), $0.endpoint.path) }, uniquingKeysWith: { first, _ in first })
        return rows.map { row in
            var row = row
            row.otherVersion = paths[key(row.endpoint)].flatMap { $0 == row.endpoint.path ? nil : $0 }
            return row
        }
    }

    // MARK: - Differences of one pair

    private static let parts: [RequestComparison.Part] = [.summary, .query, .requestHeaders, .requestBody]

    fileprivate static func items(
        _ a: SnagRequestInfo, _ b: SnagRequestInfo, parts: [RequestComparison.Part], rules: SecretRules?
    ) -> [Item] {
        let isFinished = !a.isAwaitingResponse && !b.isAwaitingResponse
        return RequestComparison(a: a, b: b, rules: rules, parts: parts).sections.flatMap { section in
            section.differences.map { Item(part: section.part, difference: $0) }
        }.filter { item in
            guard item.part == .summary else { return true }
            // The status of a failed request already says that it failed.
            return item.difference.path != "error" && (isFinished || item.difference.path != "status")
        }
    }

    /// Differences that are the same one. A header only one side sends counts whatever its value is.
    private struct RepeatKey: Hashable {
        let part: RequestComparison.Part
        let kind: RequestComparison.Kind
        let path: String
        let a: String?
        let b: String?

        init(_ item: Item) {
            part = item.part
            kind = item.difference.kind
            path = item.difference.path
            let hasValue = item.part != .requestHeaders || kind == .changed
            a = hasValue ? item.difference.a : nil
            b = hasValue ? item.difference.b : nil
        }
    }

    // MARK: - Endpoints

    struct Group: Sendable {
        let endpoint: Endpoint
        var calls: [Call]
    }

    /// Calls of each endpoint in the order it was first called. An endpoint one run did not call is matched
    /// with the same path on another server, such as staging and production.
    private static func groups(_ a: [Call], _ b: [Call]) -> [(a: Group?, b: Group?)] {
        let left = byEndpoint(a)
        var right = byEndpoint(b)
        let calledByA = Set(left.map(\.endpoint)), calledByB = Set(right.map(\.endpoint))
        var result: [(a: Group?, b: Group?)] = []
        for group in left {
            let index = right.firstIndex { $0.endpoint == group.endpoint } ?? right.firstIndex {
                !calledByB.contains(group.endpoint) && !calledByA.contains($0.endpoint) && group.endpoint.path != "/"
                    && $0.endpoint.method == group.endpoint.method && $0.endpoint.path == group.endpoint.path
                    && $0.endpoint.operation == group.endpoint.operation
            }
            result.append((group, index.map { right.remove(at: $0) }))
        }
        return result + right.map { (nil, $0) }
    }

    /// The calls of each endpoint, in the order it was first called.
    static func byEndpoint(_ calls: [Call]) -> [Group] {
        var groups: [Group] = []
        var indices: [Endpoint: Int] = [:]
        for call in calls {
            let endpoint = Endpoint(call.info)
            if let index = indices[endpoint] {
                groups[index].calls.append(call)
            } else {
                indices[endpoint] = groups.count
                groups.append(Group(endpoint: endpoint, calls: [call]))
            }
        }
        return groups
    }
}

extension RunComparison.Endpoint {

    init(_ info: SnagRequestInfo) {
        method = info.requestMethod?.rawValue ?? "REQUEST"
        let components = info.url.flatMap { URLComponents(string: $0) }
        let port = components?.port.map { ":\($0)" } ?? ""
        server = (components?.host?.lowercased() ?? "") + port
        let parts = (components?.path ?? "").split(separator: "/")
        path = "/" + parts.map { EndpointHistory.isIdentifier($0) ? "{id}" : String($0) }.joined(separator: "/")
        operation = parts.last?.lowercased() == "graphql" ? Self.operation(of: info, query: components?.queryItems ?? []) : nil
    }

    private static func operation(of info: SnagRequestInfo, query: [URLQueryItem]) -> String? {
        if let name = query.first(where: { $0.name == "operationName" })?.value { return name }
        guard let data = info.requestBodyData,
              case .object(let body)? = JSONValue(data: data) else { return nil }
        if case .string(let name)? = body["operationName"], !name.isEmpty { return name }
        guard case .string(let document)? = body["query"],
              let match = document.firstMatch(of: /(?:query|mutation|subscription)\s+([A-Za-z_][A-Za-z0-9_]*)/) else { return nil }
        return String(match.1)
    }
}

// MARK: - Pairing

/// Decides which call of run A answers to which call of run B among the calls of one endpoint.
private enum RunPairing {

    /// Larger groups pair by their address and order, because comparing every call with every other takes too long.
    static let maxCompared = 8

    typealias Call = RunComparison.Call

    static func pairs(_ a: [Call], _ b: [Call], noise: RunNoise, rules: SecretRules) -> [(Call, Call)] {
        var left = Array(a.enumerated()), right = Array(b.enumerated())
        var found: [(offset: Int, a: Call, b: Call)] = []

        /// Pairs calls whose keys are equal, in order.
        func match(by key: (SnagRequestInfo) -> String) {
            var waiting = Dictionary(grouping: right.reversed()) { key($0.element.info) }
            var taken = Set<Int>()
            left.removeAll { call in
                guard let other = waiting[key(call.element.info)]?.popLast() else { return false }
                found.append((call.offset, call.element, other.element))
                taken.insert(other.offset)
                return true
            }
            right.removeAll { taken.contains($0.offset) }
        }

        match { address($0) + "\n" + ($0.requestBody ?? "") }
        if left.count <= maxCompared, right.count <= maxCompared {
            var scores: [(count: Int, distance: Int, a: Int, b: Int)] = []
            for (i, one) in left.enumerated() {
                for (j, other) in right.enumerated() {
                    let items = RunComparison.items(
                        one.element.info, other.element.info, parts: [.summary, .query, .requestBody], rules: rules)
                    scores.append((items.count { !noise.isNoise($0) }, abs(i - j), i, j))
                }
            }
            scores.sort { ($0.count, $0.distance, $0.a, $0.b) < ($1.count, $1.distance, $1.a, $1.b) }
            var usedA = Set<Int>(), usedB = Set<Int>()
            for score in scores where !usedA.contains(score.a) && !usedB.contains(score.b) {
                usedA.insert(score.a)
                usedB.insert(score.b)
                found.append((left[score.a].offset, left[score.a].element, right[score.b].element))
            }
        } else {
            match(by: address)
            match { address($0).prefix { $0 != "?" }.description }
            match { _ in "" }
        }
        return found.sorted { $0.offset < $1.offset }.map { ($0.a, $0.b) }
    }

    /// The path and query, without the server.
    private static func address(_ info: SnagRequestInfo) -> String {
        guard let url = info.url, let components = URLComponents(string: url) else { return info.url ?? "" }
        return components.percentEncodedPath + "?" + (components.percentEncodedQuery ?? "")
    }
}

// MARK: - Noise

/// Tells values that change on every run from values the app chose.
struct RunNoise: Sendable {

    let rules: SecretRules
    /// Header names, normalized, with a new value in every call of both runs.
    private let perCallHeaders: Set<String>

    /// Headers the system or the HTTP library writes, not the app.
    static let transportHeaders: Set<String> = [
        "useragent", "contentlength", "host", "connection", "acceptencoding", "transferencoding", "ifnonematch",
        "ifmodifiedsince", "traceparent", "tracestate", "sentrytrace", "baggage",
    ]

    init(a: [RunComparison.Call], b: [RunComparison.Call], rules: SecretRules) {
        self.rules = rules
        perCallHeaders = Self.changingHeaders(a).intersection(Self.changingHeaders(b))
    }

    private static func changingHeaders(_ calls: [RunComparison.Call]) -> Set<String> {
        var values: [String: [String]] = [:]
        for call in calls {
            for (name, value) in call.info.requestHeaders ?? [:] { values[SecretRules.normalize(name), default: []].append(value) }
        }
        return Set(values.filter { $0.value.count >= 3 && Set($0.value).count == $0.value.count }.keys)
    }

    func isNoise(_ item: RunComparison.Item) -> Bool {
        let difference = item.difference
        let name = Self.name(of: difference.path)
        if item.part == .requestHeaders, Self.transportHeaders.contains(SecretRules.normalize(name)) { return true }
        // A header, parameter or field that one run lacks is always worth reporting.
        guard difference.kind == .changed, let a = difference.a, let b = difference.b else { return false }
        if item.part == .summary {
            return (difference.path == "status" && Set([a, b]) == ["200", "304"])
                || (difference.path == "path" && Self.differOnlyInUUIDs(a, b))
        }
        if rules.isSecret(name) { return true }
        if item.part == .requestHeaders, perCallHeaders.contains(SecretRules.normalize(name)) { return true }
        return Self.changesOnEveryRun(a, b)
    }

    /// `$.user["a.b"][0]` is named `a.b`. Headers and parameters are their own name.
    private static func name(of path: String) -> String {
        guard path.hasPrefix("$") else { return path }
        let field = path.replacing(/(\[\d+\])+$/, with: "")
        if let match = field.firstMatch(of: /\["((?:[^"\\]|\\.)*)"\]$/) { return String(match.1) }
        return field.split(separator: ".").last.map(String.init) ?? field
    }

    private static func differOnlyInUUIDs(_ a: String, _ b: String) -> Bool {
        let left = a.split(separator: "/"), right = b.split(separator: "/")
        return left.count == right.count && zip(left, right).allSatisfy {
            $0 == $1 || (isRandomId(String($0)) && isRandomId(String($1)))
        }
    }

    static func changesOnEveryRun(_ a: String, _ b: String) -> Bool {
        let left = a.trimmingCharacters(in: ["\""]), right = b.trimmingCharacters(in: ["\""])
        if isRandomId(left), isRandomId(right) { return true }
        guard let one = time(left), let other = time(right) else { return false }
        return abs(one.timeIntervalSince(other)) < 30 * 86_400
    }

    private static func isRandomId(_ text: String) -> Bool {
        if text.count == 32 { return text.allSatisfy(\.isHexDigit) }
        // Some ids are a UUID with the time added.
        return UUID(uuidString: String(text.prefix(36))) != nil && text.dropFirst(36).wholeMatch(of: /([-_]\d{10,13})?/) != nil
    }

    /// An ISO 8601 time, or a Unix time in seconds or milliseconds.
    private static func time(_ text: String) -> Date? {
        if let number = Double(text) {
            switch number {
            case 1.5e9...2.5e9: return Date(timeIntervalSince1970: number)
            case 1.5e12...2.5e12: return Date(timeIntervalSince1970: number / 1_000)
            default: return nil
            }
        }
        return (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}
