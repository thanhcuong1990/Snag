import Foundation

/// A query for what Snag concludes from the requests of one app.
struct InsightQuery: Equatable, Sendable {

    enum Command: String, CaseIterable, Sendable {
        case check, events
        case apiChanges = "api_changes"
        case specCheck = "spec_check"
        case flowCheck = "flow_check"
    }

    var command: Command
    var side = RunQuery.Side()
    var url: String?
    /// Text the name or a property of an event contains.
    var search: String?
    /// The spec to check against. Nil means the one chosen in Snag.
    var spec: String?
    /// Also list fields that the spec does not have.
    var showExtra = false
    /// What a checked flow must have sent.
    var expecting = FlowCheck.Expectations()
    var limit: Int?
    var reveal = false

    static let defaultLimit = 100

    /// Nil when the query's command is not one of these.
    static func parse(_ data: Data, now: Date) throws(QueryError) -> InsightQuery? {
        guard let object = try? JSONSerialization.boundedObject(with: data), let fields = object as? [String: Any],
              let command = (fields["command"] as? String).flatMap({ Command(rawValue: $0.lowercased()) }) else { return nil }
        let reader = FieldReader(fields: fields)
        let own: [String] = switch command {
        case .events: ["search"]
        case .specCheck: ["spec", "showExtra"]
        case .flowCheck: ["spec", "expectEvents", "expectUrls"]
        case .check, .apiChanges: []
        }
        try reader.allow(Set(["bundle", "device", "since", "until", "url", "limit", "reveal"]).union(own))
        var query = InsightQuery(command: command)
        query.side = try RunQuery.side("", reader, now: now)
        query.url = try reader.string("url")
        query.search = try reader.string("search")
        query.spec = try reader.string("spec")
        query.showExtra = try reader.bool("showExtra") ?? false
        query.expecting.events = try reader.strings("expectEvents")
        query.expecting.urls = try reader.strings("expectUrls")
        query.limit = try reader.integer("limit", in: 1...QueryRequest.maxLimit)
        query.reveal = try reader.bool("reveal") ?? false
        return query
    }
}

extension QueryEngine {

    /// `changes` are the API changes of the app, or nil when Snag does not watch for them.
    func reply(to query: InsightQuery, changes: [APIChange]? = nil) throws(QueryError) -> Data {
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
        case .specCheck:
            guard let (file, spec) = try spec(for: query) else {
                throw .badRequest("No spec is chosen. Pass “spec” with the path of an OpenAPI file, or choose one in Capture > API Spec.")
            }
            let check = SpecCheck(run.calls, spec: spec)
            let findings = check.findings.filter { query.showExtra || $0.mismatch.kind.canBreak }
            return Self.encode(SpecResult(
                source: run.summary, spec: .init(path: file.path, title: spec.title, endpoints: spec.operationCount),
                requests: check.requests, checked: check.checked, extraFields: check.extraFields,
                findings: findings.prefix(limit).map(SpecResult.Row.init), omitted: max(0, findings.count - limit)))
        case .flowCheck:
            let spec = try spec(for: query).map { FlowCheck.Spec.checked(SpecCheck(run.calls, spec: $0.spec)) } ?? .none
            let check = FlowCheck(
                run.calls, rules: snapshot.secrets, spec: spec, changes: changes,
                expecting: query.expecting, limit: query.limit ?? FlowCheck.defaultLimit)
            return Self.encode(FlowResult(source: run.summary, passed: check.passed, steps: check.steps.map(FlowResult.Row.init)))
        case .apiChanges:
            throw .badRequest("“api_changes” is answered from what Snag learned, not from a snapshot.")
        }
    }

    /// The spec to check against, or nil when none is chosen.
    private func spec(for query: InsightQuery) throws(QueryError) -> (file: URL, spec: OpenAPISpec)? {
        guard let file = query.spec.map({ URL(fileURLWithPath: $0) }) ?? SpecCheck.chosenFile else { return nil }
        do {
            return (file, try OpenAPISpecFile.shared.load(file).spec)
        } catch {
            throw .badRequest("Snag could not read the spec at \(file.path). \(error.localizedDescription)")
        }
    }

    private struct FlowResult: Encodable {

        struct Row: Encodable {
            let title: String
            let step: FlowCheck.Step

            init(_ step: FlowCheck.Step) {
                title = step.kind.title
                self.step = step
            }
        }

        let source: RunSummary
        /// False when a step failed.
        let passed: Bool
        let steps: [Row]
    }

    private struct EventsResult: Encodable {
        let source: RunSummary
        /// Oldest first.
        let events: [AnalyticsEvent]
        let omitted: Int
    }

    private struct SpecResult: Encodable {

        struct Spec: Encodable {
            let path: String
            let title: String
            let endpoints: Int
        }

        struct Row: Encodable {
            let message: String
            let canBreak: Bool
            let finding: SpecCheck.Finding

            init(_ finding: SpecCheck.Finding) {
                message = finding.mismatch.message { $0 }
                canBreak = finding.mismatch.kind.canBreak
                self.finding = finding
            }
        }

        let source: RunSummary
        let spec: Spec
        /// Requests to the spec's servers, and how many of their bodies were compared.
        let requests: Int
        let checked: Int
        /// Fields the spec does not have, listed only on request.
        let extraFields: Int
        let findings: [Row]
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
        let found = matching(watcher.changes)
        let limit = limit ?? Self.defaultLimit
        return ChangesResult(
            watching: watcher.isOn,
            changes: found.prefix(limit).map { ChangeRow(message: $0.message { $0 }, canBreak: $0.kind.canBreak, change: $0) },
            omitted: max(0, found.count - limit))
    }

    /// The changes in this query's app, times and URLs.
    func matching(_ changes: [APIChange]) -> [APIChange] {
        changes.filter { change in
            (side.bundle == nil || change.bundleId == side.bundle) && side.range.contains(change.time)
                && (url.map { (change.endpoint.server + change.endpoint.path).localizedCaseInsensitiveContains($0) } ?? true)
        }
    }
}
