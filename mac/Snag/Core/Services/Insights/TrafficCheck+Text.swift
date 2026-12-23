import Foundation

extension TrafficCheck.Kind {

    /// English, and the key of its translation.
    var title: String {
        switch self {
        case .failing: "Failing Requests"
        case .insecure: "Not Encrypted"
        case .secretInURL: "Secrets in the URL"
        case .duplicate: "Sent Twice"
        case .frequent: "Called Very Often"
        case .oneByOne: "One Request per Item"
        case .unchanged: "Same Response Again"
        case .sequential: "One After Another"
        case .slow: "Slow"
        case .large: "Large Responses"
        }
    }

    var advice: String {
        switch self {
        case .failing: "Open one to see what the server answered."
        case .insecure: "Anyone on the same network can read and change these. Use https."
        case .secretInURL: "Servers and proxies write URLs to their logs. Send secrets in a header or the body."
        case .duplicate: "The same request was sent again within a second. The screen may load its data twice."
        case .frequent: "Check that a timer or a screen that redraws does not cause these."
        case .oneByOne: "One request for all the items is usually faster."
        case .unchanged: "Keep the response, or let the server answer 304 Not Modified."
        case .sequential: "Each waited for the one before. Send them together if they do not need each other's results."
        case .slow: "The usual time of the requests that worked."
        case .large: "Ask for fewer items or fields, or for a smaller image."
        }
    }
}

extension TrafficCheck.Finding {

    /// What was found, in one sentence. `localize` translates its English formats.
    func message(_ localize: (String) -> String) -> String {
        func text(_ format: String, _ values: any CVarArg...) -> String { String(format: localize(format), arguments: values) }
        let time = OverviewRepresentation.formatDuration(Double(milliseconds ?? 0))
        let size = OverviewRepresentation.formatBytes(bytes ?? 0)
        let names = (values ?? []).joined(separator: ", ")
        switch kind {
        case .failing:
            let reasons = (values ?? []).map { $0 == TrafficCheck.noResponse ? localize("no response") : $0 }
            return text("%1$d of %2$d failed: %3$@", count, total ?? count, reasons.joined(separator: ", "))
        case .insecure: return text("%d over http", count)
        case .secretInURL: return text("%1$@ in %2$d", names, count)
        case .duplicate: return count == 1 ? localize("Repeated once within a second") : text("Repeated %d times within a second", count)
        case .frequent: return text("%1$d times, usually %2$@ apart", count, time)
        case .oneByOne: return text("%d within a second", count)
        case .unchanged: return text("%1$d times, %2$@ for nothing", count, size)
        case .sequential: return text("%1$d requests took %2$@", count, time)
        case .slow: return text("Usually %@", time)
        case .large: return text("Up to %@", size)
        }
    }
}

extension TrafficCheck {

    /// The findings as Markdown to paste into a chat or a ticket.
    func markdown(source: String) -> String {
        var lines = ["## Traffic check", "", "- \(source), \(requests) \(requests == 1 ? "request" : "requests")"]
        guard !findings.isEmpty else { return (lines + ["", "Nothing to fix was found."]).joined(separator: "\n") + "\n" }
        for kind in Kind.allCases {
            let rows = findings.filter { $0.kind == kind }
            guard !rows.isEmpty else { continue }
            lines += ["", "### \(kind.title)", "", kind.advice, ""]
            for row in rows {
                let path = (row.path ?? row.endpoint.map { [$0] } ?? []).map(\.name).joined(separator: ", then ")
                let link = row.ids.first.map { " (\(RequestLink.url(for: $0).absoluteString))" } ?? ""
                lines.append("- \(RequestComparison.code(path)): \(row.message { $0 })\(link)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension RunComparison.Endpoint {
    var name: String { "\(method) \(server)\(title)" }
}
