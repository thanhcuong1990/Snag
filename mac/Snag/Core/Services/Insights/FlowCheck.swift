import Foundation

/// Whether one run of a flow went well, from everything Snag can check about it.
struct FlowCheck: Encodable, Equatable, Sendable {

    enum Status: String, Encodable, Sendable {
        case passed, failed
        /// Worth a look, but nothing is broken.
        case note
        /// Not checked, and the message says why.
        case skipped
    }

    struct Line: Encodable, Equatable, Sendable {
        let message: String
        var requestId: String?
        /// Set on a line that is only worth a look, in a step that can also fail.
        var isNote: Bool?
    }

    struct Step: Encodable, Equatable, Sendable {

        enum Kind: String, Encodable, CaseIterable, Sendable {
            case expected, baseline, requests, spec, changes, tracking, traffic
        }

        let kind: Kind
        let status: Status
        let message: String
        let lines: [Line]
        /// Lines left out because the step reached the limit.
        let omitted: Int
    }

    /// What the flow must have sent.
    struct Expectations: Equatable, Sendable {
        /// Exact names of analytics events.
        var events: [String] = []
        /// Text the URL of a request contains.
        var urls: [String] = []
    }

    enum Spec: Sendable {
        case none
        case unreadable(String)
        case checked(SpecCheck)
    }

    enum Baseline: Sendable {
        case none
        case unreadable(String)
        case checked(BaselineCheck)
    }

    let steps: [Step]

    var problems: Int { steps.count { $0.status == .failed } }
    var passed: Bool { problems == 0 }

    static let defaultLimit = 20

    /// `changes` can be from other runs too, and is nil when Snag does not watch for them. `localize` translates its English formats.
    init(
        _ calls: [RunComparison.Call], rules: SecretRules, spec: Spec, changes: [APIChange]?,
        expecting: Expectations = Expectations(), baseline: Baseline = .none, limit: Int = defaultLimit, localize: (String) -> String = { $0 }
    ) {
        func text(_ format: String, _ values: any CVarArg...) -> String { String(format: localize(format), arguments: values) }
        func step(_ kind: Step.Kind, _ status: Status, _ message: String, _ lines: [Line] = []) -> Step {
            Step(kind: kind, status: status, message: message, lines: Array(lines.prefix(limit)), omitted: max(0, lines.count - limit))
        }
        let traffic = TrafficCheck(calls, rules: rules)
        let events = AnalyticsEvent.events(in: calls, rules: rules)
        var steps: [Step] = []

        if expecting != Expectations() {
            let names = Set(events.map(\.name))
            let missing = expecting.events.filter { !names.contains($0) }.map { Line(message: text("No event named “%@”", $0)) }
                + expecting.urls.filter { url in !calls.contains { ($0.info.url ?? "").localizedCaseInsensitiveContains(url) } }
                    .map { Line(message: text("No request to a URL with “%@”", $0)) }
            steps.append(missing.isEmpty ? step(.expected, .passed, localize("Everything expected was sent"))
                : step(.expected, .failed, text("%1$d of %2$d expected were not sent", missing.count, expecting.events.count + expecting.urls.count), missing))
        }

        switch baseline {
        case .none: break
        case .unreadable(let problem): steps.append(step(.baseline, .failed, localize("The baseline could not be read"), [Line(message: problem)]))
        case .checked(let check):
            let name = check.baseline.name, lines = check.failures + check.notes
            if !check.failures.isEmpty {
                steps.append(step(.baseline, .failed, text("Missing or changed since “%1$@”: %2$d", name, check.failures.count), lines))
            } else if !check.notes.isEmpty {
                steps.append(step(.baseline, .note, text("Nothing is missing since “%1$@”, to look at: %2$d", name, check.notes.count), lines))
            } else {
                steps.append(step(.baseline, .passed, text("Same requests and events as “%@”", name)))
            }
        }

        let failing = traffic.findings.filter { $0.kind == .failing }
        let waiting = calls.filter { $0.info.isAwaitingResponse }
        if !failing.isEmpty {
            steps.append(step(.requests, .failed, text("%1$d of %2$d requests failed", failing.reduce(0) { $0 + $1.count }, calls.count),
                              failing.map { Line(message: ($0.endpoint?.name ?? "") + ": " + $0.message(localize), requestId: $0.ids.first) }))
        } else if !waiting.isEmpty {
            steps.append(step(.requests, .note, text("%1$d of %2$d requests have no response yet", waiting.count, calls.count),
                              waiting.map { Line(message: RunComparison.Endpoint($0.info).name, requestId: $0.id) }))
        } else {
            steps.append(step(.requests, .passed, text("None failed, %d sent", calls.count)))
        }

        switch spec {
        case .none: steps.append(step(.spec, .skipped, localize("No API spec is chosen")))
        case .unreadable(let problem): steps.append(step(.spec, .failed, localize("The API spec could not be read"), [Line(message: problem)]))
        case .checked(let check):
            let found = check.findings.filter(\.mismatch.kind.canBreak)
            if !found.isEmpty {
                steps.append(step(.spec, .failed, text("Differences from the API spec: %d", found.count), found.map {
                    Line(message: "\($0.endpoint.name) \($0.mismatch.place(localize)): \($0.mismatch.message(localize))", requestId: $0.ids.first)
                }))
            } else if check.checked == 0 {
                steps.append(step(.spec, .skipped, localize("No response is from an endpoint in the API spec")))
            } else {
                steps.append(step(.spec, .passed, text("Every checked response fits, %d checked", check.checked)))
            }
        }

        if let changes {
            let ids = Set(calls.map(\.id))
            let found = changes.filter { $0.kind.canBreak && ids.contains($0.requestId) }
            steps.append(found.isEmpty ? step(.changes, .passed, localize("No response changed its shape"))
                : step(.changes, .failed, text("Changes that can break an app: %d", found.count), found.map {
                    Line(message: "\($0.endpoint.name) \($0.path): \($0.message(localize))", requestId: $0.requestId)
                }))
        } else {
            steps.append(step(.changes, .skipped, localize("Snag is not watching for API changes")))
        }

        let lost = events.filter { $0.failed || $0.isRepeat }
        if events.isEmpty {
            steps.append(step(.tracking, .skipped, localize("No analytics events")))
        } else if lost.isEmpty {
            steps.append(step(.tracking, .passed, text("Each event was delivered once, %d sent", events.count)))
        } else {
            steps.append(step(.tracking, .failed, text("%1$d of %2$d analytics events went wrong", lost.count, events.count), lost.map {
                Line(message: $0.name + ": " + localize($0.failed ? "Not delivered" : "Sent twice"), requestId: $0.requestId)
            }))
        }

        let rest = traffic.findings.filter { $0.kind != .failing }
        steps.append(rest.isEmpty ? step(.traffic, .passed, localize("Nothing to improve was found"))
            : step(.traffic, .note, text("Things to improve: %d", rest.count), rest.map {
                Line(message: [localize($0.kind.title), $0.endpoint?.name, $0.message(localize)].compactMap { $0 }.joined(separator: ": "),
                     requestId: $0.ids.first)
            }))
        self.steps = steps
    }
}

extension FlowCheck.Step.Kind {
    /// English, and the key of its translation.
    var title: String {
        switch self {
        case .expected: "Expected"
        case .baseline: "Baseline"
        case .requests: "Requests"
        case .spec: "API Spec"
        case .changes: "API Changes"
        case .tracking: "Analytics"
        case .traffic: "Traffic Check"
        }
    }
}

extension FlowCheck {

    /// The result as Markdown to paste into a chat or a ticket.
    func markdown(source: String, requests: Int) -> String {
        var lines = ["## Flow check: \(passed ? "passed" : "failed")", "", "- \(source), \(requests) \(requests == 1 ? "request" : "requests")", ""]
        for step in steps {
            lines.append("- **\(step.kind.title)** (\(step.status.rawValue)): \(step.message)")
            lines += step.lines.map { line in
                "  - \(line.isNote == true ? "Note: " : "")\(line.message)" + (line.requestId.map { " (\(RequestLink.url(for: $0).absoluteString))" } ?? "")
            }
            if step.omitted > 0 { lines.append("  - \(step.omitted) more not listed") }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
