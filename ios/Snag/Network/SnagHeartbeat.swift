import Foundation

/// Tells whether the desktop app still reads one connection, and holds what it has not confirmed yet.
/// A connection whose other side lost power or its network stays open and silently takes every packet.
/// The app reads in order, so its answer to a ping confirms every packet sent before that ping.
struct SnagHeartbeat {

    enum Step: Equatable {
        case ping, wait, lost
    }

    static let interval: TimeInterval = 5
    /// Generous, because an answer waits behind large packets on a slow network.
    static let allowedMisses = 4
    /// A request is up to two packets: its start and its end.
    static let maxPackets = 500
    private static let maxBytes = 10_000_000

    private var held: [(number: Int, packet: SnagPacket)] = []
    private var heldBytes = 0
    private var sentCount = 0
    private var pingedAt: Int?
    private var misses = 0

    /// The packets to send again when the connection is lost, oldest first.
    var unconfirmed: [SnagPacket] { held.map(\.packet) }

    /// Only requests are held: the desktop app replaces a request it already has, but would list a log twice.
    mutating func sent(_ packet: SnagPacket) {
        guard packet.requestInfo != nil else { return }
        sentCount += 1
        held.append((sentCount, packet))
        heldBytes += packet.approximateBytes
        while held.count > Self.maxPackets || (held.count > 1 && heldBytes > Self.maxBytes) {
            heldBytes -= held.removeFirst().packet.approximateBytes
        }
    }

    /// Call every `interval`. Counting calls instead of time keeps a suspended app from finding every connection lost.
    mutating func tick() -> Step {
        guard pingedAt != nil else {
            pingedAt = sentCount
            misses = 0
            return .ping
        }
        misses += 1
        return misses < Self.allowedMisses ? .wait : .lost
    }

    mutating func answered() {
        guard let pingedAt else { return }
        self.pingedAt = nil
        let kept = held.drop { $0.number <= pingedAt }
        held = Array(kept)
        heldBytes = held.reduce(0) { $0 + $1.packet.approximateBytes }
    }
}
