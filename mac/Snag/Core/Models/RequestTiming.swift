import Foundation

/// Where the time of one request went, as the device measured it. A redirect starts another one.
struct RequestTiming: Codable, Equatable, Sendable {

    struct Phase: Codable, Equatable, Sendable {
        /// queued, dns, connect, tls, request, waiting or download. A newer SDK may send others.
        let name: String
        let start: Date
        let end: Date

        nonisolated var milliseconds: Double { end.timeIntervalSince(start) * 1_000 }

        /// The phase as text for a chat, a ticket or a script.
        nonisolated var plainTitle: String {
            switch name {
            case "dns": "DNS"
            case "tls": "TLS"
            case "waiting": "waiting for the server"
            default: name
            }
        }
    }

    /// Set when the request was sent more than once, such as after a redirect.
    let url: String?
    let reusedConnection: Bool?
    /// The response came from the device's cache, so there are no phases.
    let fromCache: Bool?
    let phases: [Phase]

    nonisolated init(url: String? = nil, reusedConnection: Bool? = nil, fromCache: Bool? = nil, phases: [Phase]) {
        self.url = url
        self.reusedConnection = reusedConnection
        self.fromCache = fromCache
        self.phases = phases
    }

    nonisolated func masked(_ rules: SecretRules) -> RequestTiming {
        RequestTiming(
            url: url.map { SecretMasking.maskURL($0, rules: rules) }, reusedConnection: reusedConnection,
            fromCache: fromCache, phases: phases)
    }

    /// `DNS 12 ms, connect 20 ms, waiting for the server 120 ms`
    nonisolated var summary: String {
        if fromCache == true { return "from the device's cache" }
        let times = phases.map { "\($0.plainTitle) \(Self.format($0.milliseconds))" }.joined(separator: ", ")
        return reusedConnection == true ? times + " (used an open connection)" : times
    }

    nonisolated static func format(_ milliseconds: Double) -> String {
        milliseconds < 1 ? "<1 ms" : OverviewRepresentation.formatDuration(milliseconds)
    }
}
