import Foundation

/// The calls an app made to the same endpoint, up to and including one of them.
@MainActor
struct EndpointHistory {

    /// How many calls are kept, the current one included.
    nonisolated static let limit = 20

    /// Oldest first. The last one is the current call.
    let calls: [SnagPacket]

    /// `packets` holds the app's requests, oldest first. Nil when `packet` is not one of them
    /// or its URL does not tell which operation it calls.
    init?(of packet: SnagPacket, in packets: [SnagPacket]) {
        guard let index = packets.lastIndex(where: { $0.id == packet.id }), let info = packet.requestInfo,
              let earlier = Self.calls(like: info, in: packets[..<index], info: \.requestInfo) else { return nil }
        calls = earlier + [packet]
    }

    /// The newest calls in `earlier` to the endpoint of `info`, oldest first. Nil when its URL does not tell which one it calls.
    nonisolated static func calls<Call>(
        like info: SnagRequestInfo, in earlier: ArraySlice<Call>, info read: (Call) -> SnagRequestInfo?
    ) -> [Call]? {
        guard let endpoint = endpoint(of: info) else { return nil }
        var found: [Call] = []
        for candidate in earlier.reversed() where found.count < limit - 1 {
            // Neither an answer from Snag nor a call from the Mac says how the server treats the app.
            guard let other = read(candidate), !other.isSimulated, other.resentFrom == nil,
                  Self.endpoint(of: other) == endpoint else { continue }
            found.append(candidate)
        }
        return found.reversed()
    }

    var current: SnagPacket { calls[calls.count - 1] }
    var earlier: ArraySlice<SnagPacket> { calls.dropLast() }

    var lastSuccess: SnagPacket? { earlier.last { $0.requestInfo?.succeeded == true } }

    func failureCount(now: Date) -> Int {
        calls.count { $0.hasFailed(now: now) }
    }

    /// The median duration of the earlier calls that succeeded, in milliseconds.
    var usualMs: Double? { Slowdown.usual(earlier.compactMap(\.requestInfo))?.total }

    /// Set when the current call was clearly slower than usual.
    var slowdown: Slowdown? {
        current.requestInfo.flatMap { Slowdown(of: $0, earlier: earlier.compactMap(\.requestInfo)) }
    }

    /// Method, server and path, with numeric and UUID path parts replaced so `/items/1` and `/items/2` match.
    private nonisolated static func endpoint(of info: SnagRequestInfo) -> String? {
        guard let url = info.url else { return nil }
        let address = url.prefix { $0 != "?" && $0 != "#" }
        let parts = address.split(separator: "/", omittingEmptySubsequences: true)
        // Every GraphQL operation shares one URL.
        guard let last = parts.last, last.lowercased() != "graphql" else { return nil }
        let path = parts.map { isIdentifier($0) ? "{id}" : String($0) }.joined(separator: "/")
        return "\(info.requestMethod?.rawValue ?? "") \(path)"
    }

    /// A path part that names one item, not a kind of request.
    nonisolated static func isIdentifier(_ part: Substring) -> Bool {
        part.allSatisfy { $0.isASCII && $0.isNumber } || (part.count == 36 && UUID(uuidString: String(part)) != nil)
    }
}

extension SnagRequestInfo {

    nonisolated var duration: TimeInterval? {
        guard let startDate, let endDate else { return nil }
        return max(0, endDate.timeIntervalSince(startDate))
    }

    /// The whole response arrived, with a status below 400.
    nonisolated var succeeded: Bool {
        guard error == nil, let code = statusCode.flatMap({ Int($0) }) else { return false }
        return (200..<400).contains(code)
    }
}

extension SnagPacket {

    func hasFailed(now: Date) -> Bool {
        guard let info = requestInfo else { return false }
        if info.isAwaitingResponse { return hasTimedOut(now: now) }
        return !info.succeeded
    }
}
