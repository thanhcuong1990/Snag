import Foundation

extension RunComparison {

    /// One run as the report introduces it.
    struct Side: Sendable {
        let source: String
        let requests: Int
    }

    /// The comparison as Markdown to paste into a chat or a ticket.
    func markdown(a: Side, b: Side) -> String {
        var lines = ["## Run comparison", ""]
        for (name, side) in [("A", a), ("B", b)] {
            lines.append("- \(name): \(side.source), \(side.requests) \(side.requests == 1 ? "request" : "requests")")
        }
        guard !isIdentical else {
            return (lines + ["", "Both runs sent the same requests."] + footnote + timingLines).joined(separator: "\n") + "\n"
        }
        func section(_ title: String, _ rows: [String]) {
            if !rows.isEmpty { lines += ["", "### \(title)", ""] + rows }
        }
        section("Only in A", onlyInA.map { "- \(Self.name($0.endpoint)), \(Self.times($0.a.count))\(Self.version($0, in: "B"))" })
        section("Only in B", onlyInB.map { "- \(Self.name($0.endpoint)), \(Self.times($0.b.count))\(Self.version($0, in: "A"))" })
        section("Called a different number of times", differentCounts.map {
            "- \(Self.name($0.endpoint)): A \(Self.times($0.a.count)), B \(Self.times($0.b.count))"
        })
        section("Different in several requests", repeated.map { "\(Self.line($0.item)) (\($0.calls) requests)" })
        section("Sent differently", changed.flatMap { pair in
            ["- \(Self.name(pair.endpoint))"] + pair.differences.map { "  \(Self.line($0))" }
                + (pair.omitted > 0 ? ["  - \(pair.omitted) more not listed"] : [])
                + ["  - A \(RequestLink.url(for: pair.a).absoluteString), B \(RequestLink.url(for: pair.b).absoluteString)"]
        })
        return (lines + footnote + timingLines).joined(separator: "\n") + "\n"
    }

    private var timingLines: [String] {
        guard !timing.isEmpty else { return [] }
        return ["", "### Slower in one run", ""] + timing.map { row in
            let side = { (ms: Double, calls: Int) in RequestTiming.format(ms) + (calls > 1 ? " (median of \(calls))" : "") }
            return "- \(Self.name(row.endpoint)): A \(side(row.aMs, row.callsA)), B \(side(row.bMs, row.callsB))"
                + (row.cause.map { "; in \(row.isSlowerInB ? "B" : "A") \($0.text())" } ?? "")
        }
    }

    private var footnote: [String] {
        guard ignored > 0 else { return [] }
        return ["", "Left out: \(ignored) differences in values that change on every run, such as times, tokens and random ids."]
    }

    private static func name(_ endpoint: Endpoint) -> String {
        RequestComparison.code(endpoint.name)
    }

    private static func version(_ row: Tally, in other: String) -> String {
        row.otherVersion.map { " (\(other) calls \(RequestComparison.code($0)))" } ?? ""
    }

    private static func times(_ count: Int) -> String { count == 1 ? "once" : "\(count) times" }

    private static func line(_ item: Item) -> String {
        let text = RequestComparison.line(item.difference)
        return item.part == .summary ? text : "- \(item.part.title), " + text.dropFirst(2)
    }
}
