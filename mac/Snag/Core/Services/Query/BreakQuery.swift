import Foundation

/// A query that starts, reads or ends a Break My App run.
enum BreakQuery: Equatable, Sendable {

    struct Start: Equatable, Sendable {
        var id: String
        var changes = BreakCase.Change.common
        var field: String?
        var limit = BreakRun.defaultLimit
        var settleSeconds = BreakRun.defaultSettleSeconds
    }

    case start(Start)
    case status
    case skip
    /// Nil `number` means the change the app got last.
    case mark(number: Int?, note: String)
    case stop

    static let commandNames = ["break_start", "break_status", "break_skip", "break_mark", "break_stop"]

    /// Nil when the query's command is not one of these.
    static func parse(_ data: Data) throws(QueryError) -> BreakQuery? {
        guard let object = try? JSONSerialization.boundedObject(with: data), let fields = object as? [String: Any],
              let command = (fields["command"] as? String)?.lowercased(), commandNames.contains(command) else { return nil }
        let reader = FieldReader(fields: fields)
        switch command {
        case "break_start":
            try reader.allow(["id", "changes", "field", "limit", "settleSeconds"])
            guard let id = try reader.string("id") else {
                throw .badRequest("“break_start” needs “id”, the captured request whose response to change.")
            }
            var start = Start(id: id)
            let names = try reader.strings("changes")
            if !names.isEmpty {
                start.changes = []
                for name in names {
                    guard let change = BreakCase.Change(rawValue: name.lowercased()) else {
                        let known = BreakCase.Change.allCases.map(\.rawValue).joined(separator: ", ")
                        throw .badRequest("“\(name)” is not a kind of change. Use: \(known).")
                    }
                    start.changes.insert(change)
                }
            }
            start.field = try reader.string("field")
            start.limit = try reader.integer("limit", in: 1...BreakRun.maxLimit) ?? start.limit
            start.settleSeconds = try reader.integer("settleSeconds", in: BreakRun.settleRange) ?? start.settleSeconds
            return .start(start)
        case "break_mark":
            try reader.allow(["number", "note"])
            guard let note = try reader.string("note") else { throw .badRequest("“break_mark” needs “note”, what looks wrong.") }
            return .mark(number: try reader.integer("number", in: 1...BreakRun.maxLimit), note: note)
        default:
            try reader.allow([])
            return command == "break_status" ? .status : command == "break_skip" ? .skip : .stop
        }
    }
}

/// Where a run stands. It names fields, and never holds their values.
struct BreakReport: Encodable, Equatable, Sendable {

    struct Row: Encodable, Equatable, Sendable {
        /// Counts from 1.
        let number: Int
        let change: BreakCase.Change
        let path: String
        let what: String
        /// Nil when the app has not had it yet, or it was skipped.
        let outcome: BreakRun.Outcome?
        let requests: Int?
        let requestId: String?
        let note: String?
    }

    let phase: BreakRun.Phase
    /// What has to happen next, for a run that waits.
    let next: String?
    let bundleId: String?
    let app: String?
    let device: String?
    let endpoint: RunComparison.Endpoint?
    let sourceRequest: String?
    let tested: Int
    let total: Int
    /// Changes the limit left out.
    let omitted: Int
    let current: Row?
    let problems: [Row]
    let cases: [Row]
}

extension BreakRun {

    var report: BreakReport {
        let rows = cases.map(row)
        let target = source?.rule.target
        return BreakReport(
            phase: phase, next: nextStep, bundleId: target?.bundleId, app: target?.appName, device: target?.deviceName,
            endpoint: source?.endpoint, sourceRequest: source?.packetId,
            tested: results.count, total: cases.count, omitted: omitted,
            current: isOn && cases.indices.contains(current) ? rows[current] : nil,
            problems: rows.filter { $0.outcome?.isProblem == true }, cases: rows)
    }

    private func row(_ item: BreakCase) -> BreakReport.Row {
        let result = results[item.id]
        return BreakReport.Row(
            number: item.id + 1, change: item.change, path: item.path, what: item.message { $0 },
            outcome: result?.outcome, requests: result?.requests, requestId: result?.requestId, note: result?.note)
    }

    private var nextStep: String? {
        switch phase {
        case .waiting: "Make the app load this endpoint again."
        case .watching: "Snag is checking that the app keeps running."
        case .reopen: "Open the app again."
        case .idle, .finished, .ended: nil
        }
    }

    /// The problems a run found, in Markdown.
    var markdown: String {
        let report = report
        guard let endpoint = report.endpoint else { return "" }
        var lines = ["## Break My App: \(endpoint.method) \(endpoint.server)\(endpoint.path)", ""]
        lines.append("\(report.app ?? report.bundleId ?? "The app") got \(report.tested) of \(report.total) changed responses, "
            + "each with one change to a real response. \(report.problems.count) caused a problem.")
        if report.omitted > 0 { lines.append("\(report.omitted) more changes were left out by the limit.") }
        if !report.problems.isEmpty { lines += ["", "| Change | What happened | Request |", "|---|---|---|"] }
        for row in report.problems {
            let happened = [row.outcome?.sentence, row.requests.flatMap { $0 > 1 ? "asked \($0) times" : nil }, row.note]
                .compactMap { $0 }.joined(separator: "; ").replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
            lines.append("| \(row.what.replacingOccurrences(of: "|", with: "\\|")) | \(happened) | \(row.requestId ?? "") |")
        }
        if !report.problems.isEmpty {
            lines += ["", "Find where the app reads each of these fields and make it cope with the change."]
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension BreakRun.Outcome {
    var sentence: String {
        switch self {
        case .survived: "The app kept running"
        case .stopped: "The app stopped or lost its connection"
        case .crashed: "The app stopped and was started again"
        case .wrong: "Looked wrong"
        }
    }
}

@MainActor
struct BreakQueryRunner {

    let run: BreakRun
    let clients: MockQueryRunner

    static func live() -> BreakQueryRunner { BreakQueryRunner(run: .shared, clients: .live()) }

    /// What a new run needs from the request `id`.
    func source(_ id: String) throws(QueryError) -> BreakRun.Source {
        guard let packet = clients.packet(id) else { throw .notFound("No captured request has id “\(id)”.") }
        do { return try BreakRun.source(of: packet) } catch { throw .badRequest(error.message) }
    }

    func start(_ start: BreakQuery.Start, _ source: BreakRun.Source, cases: [BreakCase]) throws(QueryError) -> BreakReport {
        guard !run.isOn else { throw .badRequest("A run is already on. End it first with break_stop.") }
        do {
            try run.start(source, cases: cases, limit: start.limit, settle: .seconds(start.settleSeconds))
        } catch { throw .badRequest(error.message) }
        return run.report
    }

    func perform(_ query: BreakQuery) throws(QueryError) -> BreakReport {
        switch query {
        case .start, .status: break
        case .skip: run.skip()
        case .stop: run.stop()
        case .mark(let number, let note):
            do { try run.mark(number.map { $0 - 1 }, note: note) } catch { throw .badRequest(error.message) }
        }
        return run.report
    }
}

extension BreakRun {

    /// Starts with what Snag knows about the app now.
    func start(_ source: Source, cases: [BreakCase], limit: Int, settle: Duration) throws(Problem) {
        let controller = SnagController.shared
        let device = controller.projectControllers.flatMap(\.deviceControllers).first { $0.clientKey == source.rule.target.clientKey }
        if device?.supportsMocks == false {
            throw Problem(message: MockRule.unsupportedMessage(source.rule.target.appName ?? source.rule.target.bundleId))
        }
        let isConnected = source.rule.target.clientKey.map(controller.connectedClients.contains) == true
        try start(source, cases: cases, limit: limit, settle: settle, isConnected: isConnected, launchId: device?.launchId)
    }
}
