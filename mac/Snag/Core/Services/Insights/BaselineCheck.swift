import Foundation

/// How one run of a flow differs from its baseline.
struct BaselineCheck: Sendable {

    let baseline: FlowBaseline
    /// The app no longer does something it did, or something has another type.
    let failures: [FlowCheck.Line]
    /// Worth a look: new calls, other counts, and response fields that depend on the server's data.
    let notes: [FlowCheck.Line]

    /// Takes the whole run, because a request that was filtered out would look missing. `localize` translates its English formats.
    init(_ calls: [RunComparison.Call], baseline: FlowBaseline, localize: (String) -> String = { $0 }) {
        func text(_ format: String, _ values: any CVarArg...) -> String { String(format: localize(format), arguments: values) }
        let run = FlowBaseline.Run(calls, url: baseline.url)
        var failures: [FlowCheck.Line] = [], notes: [FlowCheck.Line] = []
        var lostHeaders: [String: [(name: String, id: String)]] = [:], newHeaders: [String: [(name: String, id: String)]] = [:]

        /// `sender` starts each message, such as an endpoint.
        func compareSent(_ found: [Finding], sender: String, id: String) {
            for finding in found {
                let field = finding.path
                switch finding.kind {
                case .missing: failures.append(.init(message: sender + ": " + text("No longer sends %@", field), requestId: id))
                case .type(let now, let before):
                    failures.append(.init(message: sender + ": " + text("Sends %1$@ as %2$@, was %3$@", field, now, before), requestId: id))
                case .null(let before): notes.append(.init(message: sender + ": " + text("Sends %1$@ as null, was %2$@", field, before), requestId: id))
                case .added(let now): notes.append(.init(message: sender + ": " + text("Now also sends %1$@ (%2$@)", field, now), requestId: id))
                }
            }
        }

        // MARK: Requests

        var rest = run.requests
        let known = Set(baseline.requests.map(\.endpoint)), called = Set(rest.map(\.request.endpoint))
        for old in baseline.requests {
            let endpoint = old.endpoint
            // The same path on another server is the same endpoint, such as on staging and production.
            let index = rest.firstIndex { $0.request.endpoint == endpoint } ?? rest.firstIndex {
                !called.contains(endpoint) && !known.contains($0.request.endpoint) && endpoint.path != "/" && $0.request.method == old.method
                    && $0.request.path == old.path && $0.request.operation == old.operation
            }
            guard let index else {
                if old.optional != true { failures.append(.init(message: endpoint.name + ": " + text("Not called, was called %d×", old.count))) }
                continue
            }
            let new = rest.remove(at: index), name = new.request.endpoint.name, id = new.id
            for header in Self.missing(old.headers, in: new.request.headers) { lostHeaders[header, default: []].append((name, id)) }
            for header in Self.added(new.request.headers, to: old.headers) { newHeaders[header, default: []].append((name, id)) }
            failures += Self.missing(old.query, in: new.request.query).map {
                .init(message: name + ": " + text("No longer sends the parameter “%@”", $0), requestId: id)
            }
            notes += Self.added(new.request.query, to: old.query).map {
                .init(message: name + ": " + text("Now also sends the parameter “%@”", $0), requestId: id)
            }
            if let fields = old.body {
                if let body = new.body {
                    compareSent(Self.findings(fields, in: body), sender: name, id: id)
                } else {
                    failures.append(.init(message: name + ": " + localize("No longer sends a JSON body"), requestId: id))
                }
            } else if new.body != nil {
                notes.append(.init(message: name + ": " + localize("Now sends a JSON body"), requestId: id))
            }
            if let fields = old.response, let response = new.response {
                for finding in Self.findings(fields, in: response) {
                    switch finding.kind {
                    case .type(let now, let before):
                        failures.append(.init(message: name + ": " + text("Response field %1$@ is %2$@, was %3$@", finding.path, now, before), requestId: id))
                    case .null(let before):
                        notes.append(.init(message: name + ": " + text("Response field %1$@ is null, was %2$@", finding.path, before), requestId: id))
                    case .missing: notes.append(.init(message: name + ": " + text("Response field %@ is missing", finding.path), requestId: id))
                    case .added: break
                    }
                }
            }
            if new.request.count != old.count {
                notes.append(.init(message: name + ": " + text("Called %1$d×, was %2$d×", new.request.count, old.count), requestId: id))
            }
        }
        func addHeaders(_ found: [String: [(name: String, id: String)]], _ one: String, _ several: String, to lines: inout [FlowCheck.Line]) {
            for (header, calls) in found.sorted(by: { $0.key < $1.key }) {
                if calls.count >= RunComparison.minimumRepeats {
                    lines.append(.init(message: text(several, header, calls.count), requestId: calls[0].id))
                } else {
                    lines += calls.map { .init(message: $0.name + ": " + text(one, header), requestId: $0.id) }
                }
            }
        }
        addHeaders(lostHeaders, "No longer sends the header “%@”", "The header “%1$@” is no longer sent to %2$d endpoints", to: &failures)
        addHeaders(newHeaders, "Now also sends the header “%@”", "The header “%1$@” is new in calls to %2$d endpoints", to: &notes)
        notes += rest.map { .init(message: $0.request.endpoint.name + ": " + text("New, called %d×", $0.request.count), requestId: $0.id) }

        // MARK: Events

        var events = run.events
        let sent = Set(events.map { [$0.event.name, $0.event.service] })
        for old in baseline.events {
            let isSent = sent.contains([old.name, old.service])
            // An own server has another name on staging than on production.
            let index = events.firstIndex { $0.event.name == old.name && (!isSent || $0.event.service == old.service) }
            let sender = text("Event “%@”", old.name)
            guard let index else {
                if old.optional != true { failures.append(.init(message: sender + ": " + text("Not sent, was sent %d×", old.count))) }
                continue
            }
            let new = events.remove(at: index)
            compareSent(Self.findings(old.properties, in: new.event.properties), sender: sender, id: new.id)
            if new.event.count != old.count {
                notes.append(.init(message: sender + ": " + text("Sent %1$d×, was %2$d×", new.event.count, old.count), requestId: new.id))
            }
        }
        notes += events.map { .init(message: text("Event “%@”", $0.event.name) + ": " + text("New, sent %d×", $0.event.count), requestId: $0.id) }

        self.baseline = baseline
        self.failures = failures
        self.notes = notes.map { line in
            var line = line
            line.isNote = true
            return line
        }
    }

    // MARK: - Fields

    private struct Finding {
        enum Kind {
            case missing
            case type(now: String, before: String)
            case null(before: String)
            case added(now: String)
        }
        let path: String
        let kind: Kind
    }

    /// The names every call had that some call now lacks.
    private static func missing(_ old: [String]?, in new: [String]?) -> [String] {
        (old ?? []).filter { !$0.hasSuffix("?") && new?.contains($0) != true }
    }

    private static func added(_ new: [String]?, to old: [String]?) -> [String] {
        let known = Set((old ?? []).map { $0.trimmingSuffix("?") })
        return (new ?? []).map { $0.trimmingSuffix("?") }.filter { !known.contains($0) }
    }

    private static func findings(_ old: FlowBaseline.Fields, in shape: APIShape) -> [Finding] {
        var found = old.compactMap { path, field -> Finding? in
            if !field.isOptional, shape.isMissingSomewhere(path) { return Finding(path: path, kind: .missing) }
            return shape.fields[path].flatMap { change(path, field.types, $0.types) }
        }
        found += shape.fields.compactMap { path, field in
            guard old[path] == nil, !path.hasSuffix(".{key}"), let parent = APIShape.parent(of: path),
                  old[parent]?.types.contains(.object) == true else { return nil }
            return Finding(path: path, kind: .added(now: APIShape.name(field.types)))
        }
        return found.sorted { $0.path < $1.path }
    }

    private static func findings(_ old: FlowBaseline.Fields, in new: FlowBaseline.Fields) -> [Finding] {
        Set(old.keys).union(new.keys).sorted().compactMap { name in
            switch (old[name], new[name]) {
            case let (before?, now?):
                if !before.isOptional, now.isOptional { return Finding(path: name, kind: .missing) }
                return change(name, before.types, now.types)
            case let (before?, nil): return before.isOptional ? nil : Finding(path: name, kind: .missing)
            case let (nil, now): return now.map { Finding(path: name, kind: .added(now: APIShape.name($0.types))) }
            }
        }
    }

    private static func change(_ path: String, _ before: Set<APIShape.ValueType>, _ now: Set<APIShape.ValueType>) -> Finding? {
        let types = now.subtracting(before), known = before.subtracting([.null])
        // A field that was only null says nothing about its type.
        guard !types.isEmpty, !known.isEmpty else { return nil }
        if types == [.null] { return Finding(path: path, kind: .null(before: APIShape.name(known))) }
        return Finding(path: path, kind: .type(now: APIShape.name(types.subtracting([.null])), before: APIShape.name(known)))
    }
}
