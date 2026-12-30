import Foundation

/// The requests that loaded one video or song.
struct StreamGroup: Identifiable {
    /// The address of the video.
    let id: String
    /// Oldest first.
    let packets: [SnagPacket]

    var bytes: Int { packets.reduce(0) { $0 + ($1.requestInfo?.responseDataByteCount ?? 0) } }

    func failureCount(now: Date) -> Int { packets.count { $0.hasFailed(now: now) } }
}

/// A line of the request list.
enum RequestListRow: Identifiable {
    case request(SnagPacket, isInStream: Bool)
    case stream(StreamGroup, isExpanded: Bool)

    var id: String {
        switch self {
        case .request(let packet, _): packet.id
        case .stream(let group, _): "stream " + group.id
        }
    }

    func holds(_ packet: SnagPacket) -> Bool {
        switch self {
        case .request(let own, _): own === packet
        case .stream(let group, let isExpanded): !isExpanded && group.packets.contains { $0 === packet }
        }
    }

    /// `packets` as rows, in the same order. Requests of one video become one row where its first request is.
    static func rows(_ packets: [SnagPacket], order: SortOrder, expanded: Set<String>) -> [RequestListRow] {
        var streams: [String: [SnagPacket]] = [:]
        for packet in packets { if let stream = packet.stream { streams[stream, default: []].append(packet) } }
        return packets.flatMap { packet -> [RequestListRow] in
            guard let stream = packet.stream, let members = streams[stream], members.count > 1 else {
                return [.request(packet, isInStream: false)]
            }
            guard packet === (order == .ascending ? members.first : members.last) else { return [] }
            let isExpanded = expanded.contains(stream)
            let group = StreamGroup(id: stream, packets: order == .ascending ? members : members.reversed())
            return [.stream(group, isExpanded: isExpanded)]
                + (isExpanded ? members.map { .request($0, isInStream: true) } : [])
        }
    }
}
