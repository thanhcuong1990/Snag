import Foundation

/// Where the time of one request went. A redirect starts another one.
public struct SnagRequestTiming: Sendable, Codable, Equatable {

    public struct Phase: Sendable, Codable, Equatable {
        /// queued, dns, connect, tls, request, waiting or download.
        public var name: String
        public var start: Date
        public var end: Date

        public init(name: String, start: Date, end: Date) {
            self.name = name
            self.start = start
            self.end = end
        }
    }

    /// Without user info, query and fragment. Set when there is more than one.
    public var url: String?
    /// True when the request used a connection that was already open.
    public var reusedConnection: Bool?
    /// True when the response came from the device's cache.
    public var fromCache: Bool?
    /// In order and without overlap.
    public var phases: [Phase]

    public init(url: String? = nil, reusedConnection: Bool? = nil, fromCache: Bool? = nil, phases: [Phase]) {
        self.url = url
        self.reusedConnection = reusedConnection
        self.fromCache = fromCache
        self.phases = phases
    }
}
