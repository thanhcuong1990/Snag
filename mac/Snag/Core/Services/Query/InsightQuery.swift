import Foundation

/// A query for what Snag concludes from the requests of one app.
struct InsightQuery: Equatable, Sendable {

    enum Command: String, CaseIterable, Sendable {
        case check, events
        case apiChanges = "api_changes"
    }

    var command: Command
    var side = RunQuery.Side()
    var url: String?
    /// Text the name or a property of an event contains.
    var search: String?
    var limit: Int?
    var reveal = false

    static let defaultLimit = 100

    /// Nil when the query's command is not one of these.
    static func parse(_ data: Data, now: Date) throws(QueryError) -> InsightQuery? {
        guard let object = try? JSONSerialization.jsonObject(with: data), let fields = object as? [String: Any],
              let command = (fields["command"] as? String).flatMap({ Command(rawValue: $0.lowercased()) }) else { return nil }
        let reader = FieldReader(fields: fields)
        try reader.allow(Set(["bundle", "device", "since", "until", "url", "limit", "reveal"]).union(command == .events ? ["search"] : []))
        var query = InsightQuery(command: command)
        query.side = try RunQuery.side("", reader, now: now)
        query.url = try reader.string("url")
        query.search = try reader.string("search")
        query.limit = try reader.integer("limit", in: 1...QueryRequest.maxLimit)
        query.reveal = try reader.bool("reveal") ?? false
        return query
    }
}

extension QueryEngine {

    func reply(to query: InsightQuery) throws(QueryError) -> Data {
        let run = try run("", query.side, filter: RunFilter(url: query.url, apiOnly: false))
        let limit = query.limit ?? InsightQuery.defaultLimit
        switch query.command {
        case .check:
            let check = TrafficCheck(run.calls, rules: snapshot.secrets)
            return Self.encode(CheckResult(
                source: run.summary, findings: check.findings.prefix(limit).map(CheckResult.Row.init),
                omitted: max(0, check.findings.count - limit)))
        case .events:
            let events = AnalyticsEvent.events(in: run.calls, rules: snapshot.secrets, reveal: query.reveal)
                .filter { $0.matches(query.search ?? "") }
            return Self.encode(EventsResult(
                source: run.summary, events: Array(events.suffix(limit)), omitted: max(0, events.count - limit)))
        case .apiChanges:
            throw .badRequest("“api_changes” is answered from what Snag learned, not from a snapshot.")
        }
    }

    private struct EventsResult: Encodable {
        let source: RunSummary
        /// Oldest first.
        let events: [AnalyticsEvent]
        let omitted: Int
    }

    private struct CheckResult: Encodable {

        struct Row: Encodable {
            let kind: TrafficCheck.Kind
            let title: String
            let message: String
            let advice: String
            let finding: TrafficCheck.Finding

            init(_ finding: TrafficCheck.Finding) {
                kind = finding.kind
                title = finding.kind.title
                message = finding.message { $0 }
                advice = finding.kind.advice
                self.finding = finding
            }
        }

        let source: RunSummary
        let findings: [Row]
        let omitted: Int
    }
}

extension InsightQuery {

    struct ChangeRow: Encodable, Sendable {
        let message: String
        let canBreak: Bool
        let change: APIChange
    }

    struct ChangesResult: Encodable, Sendable {
        let watching: Bool
        /// Newest first.
        let changes: [ChangeRow]
        let omitted: Int
    }

    @MainActor
    func changes(from watcher: APIChangeWatcher) throws(QueryError) -> ChangesResult {
        guard side.device == nil else {
            throw .badRequest("“api_changes” takes “bundle”, not “device”: Snag learns from an app on every device.")
        }
        let found = watcher.changes.filter { change in
            (side.bundle == nil || change.bundleId == side.bundle) && side.range.contains(change.time)
                && (url.map { (change.endpoint.server + change.endpoint.path).localizedCaseInsensitiveContains($0) } ?? true)
        }
        let limit = limit ?? Self.defaultLimit
        return ChangesResult(
            watching: watcher.isOn,
            changes: found.prefix(limit).map { ChangeRow(message: $0.message { $0 }, canBreak: $0.kind.canBreak, change: $0) },
            omitted: max(0, found.count - limit))
    }
}
