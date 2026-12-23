import Foundation

/// The calls an app made to the same endpoint, up to and including one of them.
@MainActor
struct EndpointHistory {

    /// How many calls are kept, the current one included.
    static let limit = 20
    /// Fewer earlier successes than this say nothing about what is usual.
    static let minimumForUsual = 3

    /// Oldest first. The last one is the current call.
    let calls: [SnagPacket]

    /// `packets` holds the app's requests, oldest first. Nil when `packet` is not one of them
    /// or its URL does not tell which operation it calls.
    init?(of packet: SnagPacket, in packets: [SnagPacket]) {
        guard let index = packets.lastIndex(where: { $0.id == packet.id }),
              let endpoint = Self.endpoint(of: packet) else { return nil }
        var earlier: [SnagPacket] = []
        for candidate in packets[..<index].reversed() where earlier.count < Self.limit - 1 {
            // Neither an answer from Snag nor a call from the Mac says how the server treats the app.
            guard candidate.requestInfo?.isSimulated != true, candidate.requestInfo?.resentFrom == nil,
                  Self.endpoint(of: candidate) == endpoint else { continue }
            earlier.append(candidate)
        }
        calls = earlier.reversed() + [packet]
    }

    var current: SnagPacket { calls[calls.count - 1] }
    var earlier: ArraySlice<SnagPacket> { calls.dropLast() }

    var lastSuccess: SnagPacket? { earlier.last { $0.requestInfo?.succeeded == true } }

    func failureCount(now: Date) -> Int {
        calls.count { $0.hasFailed(now: now) }
    }

    /// The median duration of the earlier calls that succeeded.
    var usualDuration: TimeInterval? {
        let durations = earlier.compactMap { $0.requestInfo }.filter(\.succeeded).compactMap(\.duration).sorted()
        guard durations.count >= Self.minimumForUsual else { return nil }
        let middle = durations.count / 2
        return durations.count.isMultiple(of: 2) ? (durations[middle - 1] + durations[middle]) / 2 : durations[middle]
    }

    /// How many times slower than usual the current call was, when the difference is worth noticing.
    var slowdown: Double? {
        guard let info = current.requestInfo, !info.isSimulated, info.succeeded,
              let duration = info.duration, let usual = usualDuration, usual > 0,
              duration >= usual * 2, duration - usual >= 0.1 else { return nil }
        return duration / usual
    }

    /// Method, server and path, with numeric and UUID path parts replaced so `/items/1` and `/items/2` match.
    private static func endpoint(of packet: SnagPacket) -> String? {
        guard let info = packet.requestInfo, let url = info.url else { return nil }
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
