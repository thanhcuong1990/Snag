import Foundation

/// A good run of a flow, saved as a file that later runs are checked against. It holds names and types, no values,
/// so it can be committed with the app's code.
struct FlowBaseline: Codable, Equatable, Sendable {

    /// The JSON types a field had. Written as `number`, `string|null`, or `string?` when a run may lack it.
    struct Field: Codable, Equatable, Sendable {
        var types: Set<APIShape.ValueType>
        var isOptional = false

        init(types: Set<APIShape.ValueType>, isOptional: Bool = false) {
            self.types = types
            self.isOptional = isOptional
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            isOptional = text.hasSuffix("?")
            types = Set(try text.trimmingSuffix("?").split(separator: "|", omittingEmptySubsequences: false).map { name in
                guard let type = APIShape.ValueType(rawValue: String(name)) else {
                    throw DecodingError.dataCorruptedError(in: container, debugDescription: "“\(text)” is not a type.")
                }
                return type
            })
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(types.sorted().map(\.rawValue).joined(separator: "|") + (isOptional ? "?" : ""))
        }
    }

    /// By path, such as `$.items[].price`.
    typealias Fields = [String: Field]

    struct Request: Codable, Equatable, Sendable {
        let method: String
        let server: String
        let path: String
        let operation: String?
        var count: Int
        /// A run may lack this request. Set by hand.
        var optional: Bool?
        /// Names in lower case. One that ends in `?` was not in every call. Nil when there were none.
        var headers: [String]?
        var query: [String]?
        /// Nil when no call had a JSON body.
        var body: Fields?
        var response: Fields?

        var endpoint: RunComparison.Endpoint { .init(method: method, server: server, path: path, operation: operation) }
    }

    struct Event: Codable, Equatable, Sendable {
        let name: String
        let service: String
        var count: Int
        var optional: Bool?
        var properties: Fields
    }

    enum Problem: LocalizedError, Equatable {
        case empty
        case unreadable(String)
        case version(Int)

        var errorDescription: String? {
            switch self {
            case .empty: "This run has no API request or analytics event to save.".localized
            case .unreadable(let reason): "This is not a baseline that Snag can read. %@".localized(with: reason)
            case .version(let version): "This baseline has format %d, which needs a newer Snag.".localized(with: version)
            }
        }
    }

    /// The format of the file.
    let snagBaseline: Int
    var name: String
    /// Text the URLs of the requests contain, when only some were saved. Events are never left out.
    var url: String?
    var requests: [Request]
    var events: [Event]

    static let version = 1

    // MARK: - From a run

    init(_ calls: [RunComparison.Call], name: String, url: String? = nil) throws {
        let run = Run(calls, url: url)
        guard !run.requests.isEmpty || !run.events.isEmpty else { throw Problem.empty }
        snagBaseline = Self.version
        self.name = name
        self.url = url.flatMap { $0.isEmpty ? nil : $0 }
        requests = run.requests.map(\.request).sorted { ($0.path, $0.method, $0.server, $0.operation ?? "") < ($1.path, $1.method, $1.server, $1.operation ?? "") }
        events = run.events.map(\.event).sorted { ($0.name, $0.service) < ($1.name, $1.service) }
    }

    /// What a run sent, in the form a baseline is saved in.
    struct Run: Sendable {
        let requests: [(request: Request, body: APIShape?, response: APIShape?, id: String)]
        let events: [(event: Event, id: String)]

        init(_ calls: [RunComparison.Call], url: String?) {
            let sent = AnalyticsEvent.events(in: calls, rules: SecretRules(), reveal: true)
            // Requests that carry events are compared by their events.
            let carriers = Set(sent.map(\.requestId)), filter = RunFilter(url: url)
            let own = calls.filter { !carriers.contains($0.id) && filter.includes($0.info) }
            requests = RunComparison.byEndpoint(own).compactMap { group in
                guard let first = group.calls.first else { return nil }
                let infos = group.calls.map(\.info)
                let body = Self.shape(infos.map(\.requestBodyData))
                let response = Self.shape(infos.filter { $0.succeeded && !$0.isSimulated && !$0.isResponseBodyIncomplete }.map(\.responseBodyData))
                let endpoint = group.endpoint
                let request = Request(
                    method: endpoint.method, server: endpoint.server, path: endpoint.path, operation: endpoint.operation, count: infos.count,
                    headers: Self.names(infos.map { ($0.requestHeaders ?? [:]).keys.map { $0.lowercased() }.filter(Self.isFromApp) }),
                    query: Self.names(infos.map { $0.url.flatMap { URLComponents(string: $0) }?.queryItems?.map(\.name) ?? [] }),
                    body: body.map(Self.fields), response: response.map(Self.fields))
                return (request, body, response, first.id)
            }
            events = Dictionary(grouping: sent) { [$0.name, $0.service] }.values.sorted { $0[0].time < $1[0].time }.map { group in
                var types: [String: Set<APIShape.ValueType>] = [:]
                for property in group.flatMap(\.properties) { types[property.name, default: []].insert(property.type) }
                let optional = Set((Self.names(group.map { $0.properties.map(\.name) }) ?? []).filter { $0.hasSuffix("?") }.map { $0.trimmingSuffix("?") })
                let properties = types.map { ($0, Field(types: $1, isOptional: optional.contains($0))) }
                return (Event(name: group[0].name, service: group[0].service, count: group.count,
                              properties: Dictionary(uniqueKeysWithValues: properties)), group[0].requestId)
            }
        }

        private static func shape(_ bodies: [Data?]) -> APIShape? {
            var shape: APIShape?
            for value in bodies.compactMap({ $0.flatMap { JSONValue(data: $0) } }) {
                let next = APIShape(value)
                if shape == nil { shape = next } else { shape?.merge(next) }
            }
            return shape
        }

        private static func fields(_ shape: APIShape) -> Fields {
            Dictionary(uniqueKeysWithValues: shape.fields.map { path, field in
                (path, Field(types: field.types, isOptional: path.hasSuffix(".{key}") || shape.isMissingSomewhere(path)))
            })
        }

        /// Every name once, with a `?` after the ones that are not in every list.
        private static func names(_ lists: [[String]]) -> [String]? {
            let counts = Dictionary(lists.flatMap { Set($0) }.map { ($0, 1) }, uniquingKeysWith: +)
            return counts.isEmpty ? nil : counts.keys.sorted().map { counts[$0] == lists.count ? $0 : $0 + "?" }
        }

        /// The system adds the others.
        private static func isFromApp(_ header: String) -> Bool {
            header != "cookie" && !RunNoise.transportHeaders.contains(SecretRules.normalize(header))
        }
    }

    // MARK: - File

    init(data: Data) throws {
        struct Header: Decodable { let snagBaseline: Int }
        let decoder = JSONDecoder()
        do {
            let version = try decoder.decode(Header.self, from: data).snagBaseline
            guard version == Self.version else { throw Problem.version(version) }
            self = try decoder.decode(Self.self, from: data)
        } catch let error as DecodingError {
            throw Problem.unreadable(Self.reason(error))
        }
    }

    /// Sorted, so that a new version of the file shows only what changed.
    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }

    private static func reason(_ error: DecodingError) -> String {
        func place(_ context: DecodingError.Context) -> String {
            let path = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return path.isEmpty ? "" : " (\(path))"
        }
        return switch error {
        case .keyNotFound(let key, let context): "“\(key.stringValue)” is missing\(place(context))."
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context): context.debugDescription + place(context)
        @unknown default: error.localizedDescription
        }
    }

    /// Keeps what was marked optional in `old`, which this baseline replaces.
    func keepingOptional(of old: FlowBaseline) -> FlowBaseline {
        func names(_ new: [String]?, _ old: [String]?) -> [String]? {
            let new = new ?? [], kept = (old ?? []).filter { $0.hasSuffix("?") }
            let all = new.filter { !kept.contains($0 + "?") } + kept.filter { !new.contains($0) }
            return all.isEmpty ? nil : all.sorted()
        }
        func fields(_ new: Fields?, _ old: Fields?) -> Fields? {
            guard let new, let old else { return new }
            return new.merging(old.filter(\.value.isOptional)) { Field(types: $0.types.union($1.types), isOptional: true) }
        }
        var result = self
        for request in old.requests {
            guard let index = result.requests.firstIndex(where: { $0.endpoint == request.endpoint }) else {
                if request.optional == true { result.requests.append(request) }
                continue
            }
            result.requests[index].optional = request.optional
            result.requests[index].headers = names(result.requests[index].headers, request.headers)
            result.requests[index].query = names(result.requests[index].query, request.query)
            result.requests[index].body = fields(result.requests[index].body, request.body)
            result.requests[index].response = fields(result.requests[index].response, request.response)
        }
        for event in old.events {
            guard let index = result.events.firstIndex(where: { $0.name == event.name && $0.service == event.service }) else {
                if event.optional == true { result.events.append(event) }
                continue
            }
            result.events[index].optional = event.optional
            result.events[index].properties = fields(result.events[index].properties, event.properties) ?? [:]
        }
        result.requests.sort { ($0.path, $0.method, $0.server, $0.operation ?? "") < ($1.path, $1.method, $1.server, $1.operation ?? "") }
        result.events.sort { ($0.name, $0.service) < ($1.name, $1.service) }
        return result
    }
}

extension AnalyticsEvent.Property {

    var type: APIShape.ValueType {
        if isText { return .string }
        return switch value.first {
        case "{": .object
        case "[": .array
        case "t", "f": .bool
        case "n": .null
        default: .number
        }
    }
}

extension String {

    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
