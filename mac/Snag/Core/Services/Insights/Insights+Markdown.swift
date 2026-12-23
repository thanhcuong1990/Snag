import Foundation

extension AnalyticsEvent {

    func matches(_ text: String) -> Bool {
        text.isEmpty || name.localizedCaseInsensitiveContains(text) || service.localizedCaseInsensitiveContains(text) || properties.contains {
            $0.name.localizedCaseInsensitiveContains(text) || $0.value.localizedCaseInsensitiveContains(text)
        }
    }

    /// The events as Markdown to paste into a chat or a ticket.
    static func markdown(_ events: [AnalyticsEvent], source: String) -> String {
        var lines = ["## Analytics events", "", "- \(source), \(events.count) \(events.count == 1 ? "event" : "events"), oldest first"]
        for event in events {
            let notes = [event.isRepeat ? "sent twice" : nil, event.failed ? "not delivered (\(event.status ?? "ERR"))" : nil].compactMap { $0 }
            lines += ["", "### \(event.name)", "",
                      "- \(event.time.formatted(.iso8601)), \(event.service)" + (notes.isEmpty ? "" : ", " + notes.joined(separator: ", "))]
            lines += event.properties.map { "- `\($0.name)`: \(RequestComparison.code($0.value))" }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

extension APIChange {

    static func markdown(_ changes: [APIChange], source: String) -> String {
        var lines = ["## API changes", "", "- \(source)"]
        if changes.isEmpty { lines += ["", "No API changes."] }
        var endpoint: RunComparison.Endpoint?
        for change in changes {
            if change.endpoint != endpoint { lines += ["", "### \(change.endpoint.name)", ""] }
            endpoint = change.endpoint
            lines.append("- `\(change.path)`: \(change.message { $0 }), \(change.time.formatted(.iso8601)) (\(RequestLink.url(for: change.requestId).absoluteString))")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
