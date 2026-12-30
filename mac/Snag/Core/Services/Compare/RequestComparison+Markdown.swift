import Foundation

extension RequestComparison {

    /// One side as the report introduces it.
    struct Side: Sendable {
        let id: String
        let method: String
        let url: String
        let status: String
        let durationMs: Int?
        let source: String?
    }

    /// The comparison as Markdown to paste into a chat or a ticket.
    nonisolated func markdown(a: Side, b: Side, timing: TimingComparison?) -> String {
        var lines = ["## Request comparison", ""]
        for (name, side) in [("A", a), ("B", b)] {
            var facts = ["status \(side.status)"]
            if let duration = side.durationMs { facts.append("\(duration) ms") }
            if let source = side.source { facts.append(source) }
            lines.append("- \(name): \(side.method) \(side.url) (\(facts.joined(separator: ", ")))")
            lines.append("  \(RequestLink.url(for: side.id).absoluteString)")
        }
        guard !isIdentical else {
            return (lines + ["", "The two requests are identical."] + (timing?.markdown ?? [])).joined(separator: "\n") + "\n"
        }
        for section in sections where section.state == .different {
            lines += ["", "### \(section.part.title)", ""]
            lines += section.differences.map(Self.line)
            if section.omitted > 0 { lines.append("- \(section.omitted) more not listed") }
        }
        let same = sections.filter { $0.state == .same }.map { $0.part.title.lowercased() }
        if !same.isEmpty { lines += ["", "Same: \(same.joined(separator: ", "))."] }
        lines += timing?.markdown ?? []
        return lines.joined(separator: "\n") + "\n"
    }

    nonisolated static func line(_ difference: Difference) -> String {
        let path = code(difference.path)
        switch difference.kind {
        case .changed where difference.isHidden: return "- \(path): different values, hidden"
        case .changed: return "- \(path): A \(code(difference.a ?? "")), B \(code(difference.b ?? ""))"
        case .onlyInA: return "- \(path): only in A, \(code(difference.a ?? ""))"
        case .onlyInB: return "- \(path): only in B, \(code(difference.b ?? ""))"
        }
    }

    /// Inline code that survives backticks and line breaks in `text`.
    nonisolated static func code(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: "\\n")
        guard !flat.isEmpty else { return "(empty)" }
        return flat.contains("`") ? "`` \(flat) ``" : "`\(flat)`"
    }
}

extension RequestComparison.Part {
    nonisolated var title: String {
        switch self {
        case .summary: "Summary"
        case .query: "Query"
        case .requestHeaders: "Request headers"
        case .requestBody: "Request body"
        case .responseHeaders: "Response headers"
        case .responseBody: "Response body"
        }
    }
}
