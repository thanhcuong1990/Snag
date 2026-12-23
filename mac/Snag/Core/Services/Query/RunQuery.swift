import Foundation

/// A query that compares two runs of a flow, A and B.
struct RunQuery: Equatable, Sendable {

    struct Side: Equatable, Sendable {
        var bundle: String?
        var device: String?
        var range = RunRange.all
    }

    var a = Side()
    var b = Side()
    var filter = RunFilter()
    /// Also report values that change on every run.
    var showsIgnored = false
    var limit: Int?
    var reveal = false
    /// Compare the analytics events the runs sent, not the requests.
    var comparesEvents = false

    static let commandName = "compare_runs"
    static let eventsCommandName = "compare_events"

    /// Nil when the query's command is neither of these.
    static func parse(_ data: Data, now: Date) throws(QueryError) -> RunQuery? {
        guard let object = try? JSONSerialization.boundedObject(with: data), let fields = object as? [String: Any],
              let command = (fields["command"] as? String)?.lowercased(),
              [commandName, eventsCommandName].contains(command) else { return nil }
        let reader = FieldReader(fields: fields)
        var query = RunQuery()
        query.comparesEvents = command == eventsCommandName
        try reader.allow(Set([
            "bundleA", "deviceA", "sinceA", "untilA", "bundleB", "deviceB", "sinceB", "untilB", "url", "showIgnored", "reveal",
        ]).union(query.comparesEvents ? [] : ["allTypes", "limit"]))
        query.a = try side("A", reader, now: now)
        query.b = try side("B", reader, now: now)
        guard query.a.bundle != nil || query.a.device != nil else {
            throw .badRequest("“\(command)” needs “bundleA” or “deviceA” to say which app run A is from.")
        }
        if query.b.bundle == nil, query.b.device == nil {
            query.b.bundle = query.a.bundle
            query.b.device = query.a.device
        }
        guard query.a != query.b else {
            throw .badRequest("Run A and run B are the same requests. Name another app or device, or other times.")
        }
        query.filter.url = try reader.string("url")
        let includesAllTypes = try reader.bool("allTypes") ?? query.comparesEvents
        query.filter.apiOnly = !includesAllTypes
        query.showsIgnored = try reader.bool("showIgnored") ?? false
        query.limit = try reader.integer("limit", in: 1...QueryRequest.maxLimit)
        query.reveal = try reader.bool("reveal") ?? false
        return query
    }

    /// Reads `bundle`, `device`, `since` and `until`, each followed by `name`.
    static func side(_ name: String, _ reader: FieldReader, now: Date) throws(QueryError) -> Side {
        var side = Side(bundle: try reader.string("bundle" + name), device: try reader.string("device" + name))
        if let since = try reader.string("since" + name) { side.range.start = try QueryRequest.parseSince(since, now: now) }
        if let until = try reader.string("until" + name) { side.range.end = try QueryRequest.parseSince(until, now: now) }
        if let start = side.range.start, let end = side.range.end, start > end {
            throw .badRequest("“since\(name)” is later than “until\(name)”.")
        }
        return side
    }
}

extension QueryEngine {

    func reply(to query: RunQuery) throws(QueryError) -> Data {
        let a = try run("A", query.a, filter: query.filter)
        let b = try run("B", query.b, filter: query.filter)
        if query.comparesEvents {
            let left = AnalyticsEvent.events(in: a.calls, rules: snapshot.secrets, reveal: query.reveal)
            let right = AnalyticsEvent.events(in: b.calls, rules: snapshot.secrets, reveal: query.reveal)
            let comparison = EventComparison(a: left, b: right, rules: snapshot.secrets, showsIgnored: query.showsIgnored)
            return Self.encode(EventsResult(
                a: a.summary, b: b.summary, eventsA: left.count, eventsB: right.count,
                identical: comparison.isIdentical, comparison: comparison))
        }
        let comparison = RunComparison(
            a: a.calls, b: b.calls, rules: snapshot.secrets, reveal: query.reveal,
            showsIgnored: query.showsIgnored, limit: query.limit ?? RunComparison.defaultLimit)
        return Self.encode(RunResult(a: a.summary, b: b.summary, identical: comparison.isIdentical, comparison: comparison))
    }

    private struct RunResult: Encodable {
        let a: RunSummary
        let b: RunSummary
        let identical: Bool
        let comparison: RunComparison
    }

    private struct EventsResult: Encodable {
        let a: RunSummary
        let b: RunSummary
        let eventsA: Int
        let eventsB: Int
        /// Also true when neither run sent an event.
        let identical: Bool
        let comparison: EventComparison
    }

    struct RunSummary: Encodable {
        let app: String?
        let bundleId: String?
        let device: String
        let deviceId: String
        let requests: Int
        /// When Snag received the first and the last of them.
        let from: String
        let to: String
    }

    /// The requests of one app on one device. `name` is A or B, or empty when the query is about one app.
    func run(
        _ name: String, _ side: RunQuery.Side, filter: RunFilter
    ) throws(QueryError) -> (summary: RunSummary, calls: [RunComparison.Call]) {
        let subject = name.isEmpty ? "The query" : "Run \(name)"
        let sources = snapshot.devices.filter { device in
            guard let wanted = side.device else { return true }
            return device.id.caseInsensitiveCompare(wanted) == .orderedSame || device.name == wanted
        }.flatMap { device in
            Dictionary(grouping: device.packets, by: \.bundleId)
                .filter { side.bundle == nil || $0.key == side.bundle }
                .map { (device: device, bundleId: $0.key, packets: $0.value) }
        }
        func label(_ source: (device: QuerySnapshot.Device, bundleId: String?, packets: [QuerySnapshot.Packet])) -> String {
            "\(source.bundleId ?? "(no app id)") on \(source.device.name) [\(source.device.id)]"
        }
        guard let source = sources.first else {
            throw .notFound("\(subject) matches no app: Snag has no requests from its app and device.")
        }
        guard sources.count == 1 else {
            let names = sources.map(label).sorted().joined(separator: "; ")
            throw .badRequest("\(subject) matches several apps. Pass “bundle\(name)” and “device\(name)” for one of: \(names).")
        }
        let packets = source.packets.filter { side.range.contains($0.receivedAt) && filter.includes($0.info) }
            .sorted { $0.receivedAt < $1.receivedAt }
        guard let first = packets.first, let last = packets.last else {
            throw .notFound("\(subject) has no requests: none from \(label(source)) match its times and filters.")
        }
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let summary = RunSummary(
            app: first.app, bundleId: source.bundleId, device: source.device.name, deviceId: source.device.id,
            requests: packets.count, from: first.receivedAt.formatted(style), to: last.receivedAt.formatted(style))
        return (summary, packets.map { RunComparison.Call(id: $0.id, info: $0.info) })
    }
}
