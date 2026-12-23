import Foundation
import os
import Yams

/// An OpenAPI 3 file: which endpoints a server has and what each one answers.
struct OpenAPISpec: Sendable {

    struct Operation: Sendable {
        let method: String
        /// As written in the spec, such as `/boards/{id}`.
        let path: String
        fileprivate let segments: [Segment]
        /// By status, such as `200`, `2XX` or `default`.
        let responses: [String: JSONValue]
    }

    fileprivate enum Segment: Sendable {
        case text(String)
        case parameter(prefix: String, suffix: String)

        init(_ part: Substring) {
            if let open = part.firstIndex(of: "{"), let close = part.lastIndex(of: "}"), open < close {
                self = .parameter(prefix: String(part[..<open]), suffix: String(part[part.index(after: close)...]))
            } else {
                self = .text(part.removingPercentEncoding ?? String(part))
            }
        }

        func matches(_ part: String) -> Bool {
            switch self {
            case .text(let text): text == part
            case .parameter(let prefix, let suffix):
                part.count > prefix.count + suffix.count && part.hasPrefix(prefix) && part.hasSuffix(suffix)
            }
        }

        var isParameter: Bool { if case .parameter = self { true } else { false } }
    }

    enum Match: Sendable {
        /// `path` includes what the server puts before the endpoint.
        case operation(Operation, path: String)
        /// The server is in the spec, the endpoint is not.
        case undocumented
        case otherServer
    }

    enum Problem: LocalizedError, Equatable {
        case notAnObject, notOpenAPI, noPaths
        case unsupportedVersion(String)
        case otherFile(String)
        case unresolved(String)

        var errorDescription: String? {
            switch self {
            case .notAnObject, .notOpenAPI: "This file is not an OpenAPI spec: it has no “openapi” version.".localized
            case .noPaths: "The spec has no paths.".localized
            case .unsupportedVersion(let version): "Snag reads OpenAPI 3, and this spec is version %@.".localized(with: version)
            case .otherFile(let ref): "The spec points to another file (%@). Choose the bundled spec, which has everything in one file.".localized(with: ref)
            case .unresolved(let ref): "The spec points to %@, which it does not contain.".localized(with: ref)
            }
        }
    }

    let title: String
    let operationCount: Int
    /// Servers with a fixed host. Empty when the spec names none.
    private let hosts: Set<String>
    /// Paths that the servers put before every endpoint.
    private let basePaths: [[String]]
    /// By how many parts the path has, the most specific first.
    private let operations: [Int: [Operation]]
    private let references: [String: JSONValue]

    init(data: Data) throws {
        guard case .object(let root) = try Self.parse(data) else { throw Problem.notAnObject }
        guard let version = root["openapi"]?.plainText else { throw Problem.notOpenAPI }
        guard version.hasPrefix("3") else { throw Problem.unsupportedVersion(version) }
        guard case .object(let paths)? = root["paths"], !paths.isEmpty else { throw Problem.noPaths }

        var references: [String: JSONValue] = [:]
        try Self.collectReferences(in: .object(root), root: .object(root), into: &references)
        self.references = references

        var operations: [Int: [Operation]] = [:]
        for (path, item) in paths {
            let segments = path.split(separator: "/").map(Segment.init)
            guard case .object(let methods) = Self.resolve(item, references) else { continue }
            for (method, operation) in methods {
                guard case .object(let fields) = operation, case .object(let responses)? = fields["responses"] else { continue }
                operations[segments.count, default: []].append(
                    Operation(method: method.uppercased(), path: path, segments: segments, responses: responses))
            }
        }
        operationCount = operations.values.reduce(0) { $0 + $1.count }
        self.operations = operations.mapValues { list in
            list.sorted { a, b in
                let (first, second) = (a.segments.count(where: \.isParameter), b.segments.count(where: \.isParameter))
                return first == second ? a.path < b.path : first < second
            }
        }

        var hosts = Set<String>(), basePaths = Set<[String]>()
        if case .array(let servers)? = root["servers"] {
            for case .object(let server) in servers {
                guard let url = server["url"]?.plainText else { continue }
                let parts = url.split(separator: "://", maxSplits: 1)
                let address = parts.count == 2 ? parts[1] : Substring(url)
                let path = parts.count == 2 ? address.drop { $0 != "/" } : address
                if parts.count == 2, case let host = address.prefix(while: { $0 != "/" }).lowercased(), !host.contains("{") {
                    hosts.insert(host)
                }
                basePaths.insert(path.split(separator: "/").map(String.init))
            }
        }
        self.hosts = hosts
        self.basePaths = basePaths.isEmpty ? [[]] : basePaths.sorted { $0.count > $1.count }
        if case .object(let info)? = root["info"], let title = info["title"]?.plainText { self.title = title } else { title = "" }
    }

    // MARK: - Lookup

    func match(method: String, url: String) -> Match {
        guard let components = URLComponents(string: url), let host = components.host?.lowercased() else { return .otherServer }
        let isListed = hosts.contains(host + (components.port.map { ":\($0)" } ?? ""))
        guard isListed || hosts.isEmpty || TrafficCheck.isLocal(host) else { return .otherServer }
        let parts = components.percentEncodedPath.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        for base in basePaths where parts.starts(with: base) {
            let rest = parts.dropFirst(base.count)
            let found = operations[rest.count]?.first { operation in
                operation.method == method && zip(operation.segments, rest).allSatisfy { $0.matches($1) }
            }
            if let found { return .operation(found, path: base.map { "/" + $0 }.joined() + found.path) }
        }
        return isListed ? .undocumented : .otherServer
    }

    /// The path the spec's server puts before an endpoint that is missing from the spec. Nil when it is there, or on another server.
    func basePath(ofMissing method: String, url: String) -> [String]? {
        guard case .undocumented = match(method: method, url: url), let components = URLComponents(string: url) else { return nil }
        let parts = components.percentEncodedPath.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        return basePaths.first { parts.starts(with: $0) } ?? []
    }

    /// What `value` stands for, following `$ref`.
    func resolve(_ value: JSONValue) -> JSONValue { Self.resolve(value, references) }

    private static func resolve(_ value: JSONValue, _ references: [String: JSONValue]) -> JSONValue {
        var value = value
        // A chain this long can only be a loop.
        for _ in 0..<32 {
            guard case .object(let fields) = value, case .string(let ref)? = fields["$ref"], let target = references[ref] else { return value }
            value = target
        }
        return .null
    }

    // MARK: - Reading

    private static func parse(_ data: Data) throws -> JSONValue {
        if let json = JSONValue(data: data) { return json }
        guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        guard let node = try Yams.compose(yaml: text) else { throw Problem.notAnObject }
        return try JSONValue(node)
    }

    private static func collectReferences(in value: JSONValue, root: JSONValue, into found: inout [String: JSONValue]) throws {
        switch value {
        case .object(let fields):
            if case .string(let ref)? = fields["$ref"], found[ref] == nil {
                guard ref.hasPrefix("#") else { throw Problem.otherFile(ref) }
                guard let target = target(of: ref, in: root) else { throw Problem.unresolved(ref) }
                found[ref] = target
            }
            // Examples hold data, where “$ref” has no meaning.
            for (key, member) in fields where key != "example" && key != "examples" {
                try collectReferences(in: member, root: root, into: &found)
            }
        case .array(let items):
            for item in items { try collectReferences(in: item, root: root, into: &found) }
        default: break
        }
    }

    private static func target(of ref: String, in root: JSONValue) -> JSONValue? {
        var value = root
        for part in ref.dropFirst().split(separator: "/") {
            let name = (part.removingPercentEncoding ?? String(part)).replacing("~1", with: "/").replacing("~0", with: "~")
            switch value {
            case .object(let fields):
                guard let member = fields[name] else { return nil }
                value = member
            case .array(let items):
                guard let index = Int(name), items.indices.contains(index) else { return nil }
                value = items[index]
            default: return nil
            }
        }
        return value
    }
}

extension JSONValue {

    /// A string as it is, and a number or bool as written in JSON.
    var plainText: String? {
        switch self {
        case .string(let text): text
        case .number, .bool: text
        default: nil
        }
    }

    fileprivate init(_ node: Node) throws {
        if let mapping = node.mapping {
            var fields: [String: JSONValue] = [:]
            for (key, value) in mapping { fields[key.scalar?.string ?? ""] = try JSONValue(value) }
            self = .object(fields)
        } else if let items = node.sequence {
            self = .array(try items.map { try JSONValue($0) })
        } else if let scalar = node.scalar {
            switch Tag.Name(rawValue: node.tag.rawValue) {
            case .null: self = .null
            case .bool: self = Bool.construct(from: scalar).map(JSONValue.bool) ?? .string(scalar.string)
            case .int: self = Int.construct(from: scalar).map { .number(NSNumber(value: $0)) } ?? .string(scalar.string)
            case .float: self = Double.construct(from: scalar).map { .number(NSNumber(value: $0)) } ?? .string(scalar.string)
            default: self = .string(scalar.string)
            }
        } else {
            throw YamlError.representer(problem: "The spec uses a YAML alias that Snag cannot follow.".localized)
        }
    }
}

/// Reads a spec again only when its file changed.
final class OpenAPISpecFile: Sendable {

    static let shared = OpenAPISpecFile()

    struct Loaded: Sendable {
        let url: URL
        let modified: Date
        let spec: OpenAPISpec
    }

    private let latest = OSAllocatedUnfairLock<Loaded?>(initialState: nil)

    func load(_ url: URL) throws -> Loaded {
        guard let modified = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        if let known = latest.withLock({ $0 }), known.url == url, known.modified == modified { return known }
        let loaded = Loaded(url: url, modified: modified, spec: try OpenAPISpec(data: Data(contentsOf: url)))
        latest.withLock { $0 = loaded }
        return loaded
    }
}
