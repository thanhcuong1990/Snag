import Foundation

/// Where to find a request in its server's logs.
enum ServerLog {

    /// Headers that carry the ID a server logs, the most usual first.
    private nonisolated static let headers = ["x-request-id", "x-correlation-id", "request-id", "correlation-id"]
    nonisolated static let placeholder = "{id}"

    /// The ID the server logs the request under. `rules` leaves out one that is a secret.
    nonisolated static func requestId(of info: SnagRequestInfo, rules: SecretRules?) -> String? {
        for name in headers where rules?.isSecret(name) != true {
            // The server's answer counts first: it can replace the ID the app sent.
            if let id = value(name, in: info.responseHeaders) ?? value(name, in: info.requestHeaders) { return id }
        }
        guard rules?.isSecret("traceparent") != true, let trace = value("traceparent", in: info.requestHeaders) else { return nil }
        // version-traceId-parentId-flags
        let parts = trace.split(separator: "-")
        return parts.count >= 4 && parts[1].count == 32 ? String(parts[1]) : nil
    }

    private nonisolated static func value(_ name: String, in headers: [String: String]?) -> String? {
        let value = headers?.first { $0.key.lowercased() == name }?.value.trimmingCharacters(in: .whitespaces)
        return value?.isEmpty == false ? value : nil
    }

    /// The page for `id`, or nil when `template` is not a web address with `{id}` in it.
    nonisolated static func url(template: String, id: String) -> URL? {
        guard template.contains(placeholder),
              let encoded = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(["-", "_", "."])),
              let url = URL(string: template.replacing(placeholder, with: encoded)),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false else { return nil }
        return url
    }
}
