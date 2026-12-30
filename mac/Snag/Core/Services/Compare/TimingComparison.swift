import Foundation

/// Where the time of two requests went, side by side. Times differ on every call, so they are not differences.
struct TimingComparison: Encodable, Equatable, Sendable {

    struct Row: Encodable, Equatable, Sendable {
        /// `total` or the name of a phase.
        let phase: String
        /// Nil when the device did not measure it, 0 when the request did not go through the phase.
        let aMs: Double?
        let bMs: Double?
    }

    enum Side: String, Encodable, Sendable { case a, b }

    let rows: [Row]
    let slower: Side?
    let cause: TimeSpent.Cause?

    /// Nil when neither request has a time to compare.
    init?(a: SnagRequestInfo, b: SnagRequestInfo) {
        let left = TimeSpent(a), right = TimeSpent(b)
        guard left != nil || right != nil else { return nil }
        let used = Set((left?.phases ?? [:]).keys).union((right?.phases ?? [:]).keys)
        let names = TimeSpent.phaseOrder.filter(used.contains) + used.subtracting(TimeSpent.phaseOrder).sorted()
        rows = [Row(phase: "total", aMs: left?.total, bMs: right?.total)] + names.map { name in
            Row(phase: name, aMs: left?.phases.map { $0[name] ?? 0 }, bMs: right?.phases.map { $0[name] ?? 0 })
        }
        guard let left, let right, left.total != right.total else {
            slower = nil
            cause = nil
            return
        }
        slower = left.total > right.total ? .a : .b
        cause = left.total > right.total ? left.cause(comparedWith: right) : right.cause(comparedWith: left)
    }

    var markdown: [String] {
        let text = { (time: Double?) in time.map { $0 > 0 ? RequestTiming.format($0) : "none" } ?? "not measured" }
        let lines = rows.map { "- \($0.phase): A \(text($0.aMs)), B \(text($0.bMs))" }
        return ["", "### Timing", ""] + lines + (causeLine.map { ["", $0] } ?? [])
    }

    private var causeLine: String? {
        guard let slower, let cause else { return nil }
        return "\(slower == .a ? "A" : "B") was slower mostly because \(cause.text())."
    }
}

extension RunComparison {

    /// An endpoint that took clearly longer in one run, by the median of the calls that worked.
    struct EndpointTiming: Encodable, Equatable, Sendable {
        let endpoint: Endpoint
        let aMs: Double
        let bMs: Double
        let callsA: Int
        let callsB: Int
        /// A call of each run, to open.
        let a: String
        let b: String
        let cause: TimeSpent.Cause?

        /// A smaller difference comes from the network, not from the app or the server.
        static let minimumMs: Double = 100
        static let minimumRatio = 1.5

        init?(_ endpoint: Endpoint, a: [Call], b: [Call]) {
            let left = a.filter { $0.info.succeeded && TimeSpent($0.info) != nil }
            let right = b.filter { $0.info.succeeded && TimeSpent($0.info) != nil }
            guard let one = TimeSpent(usualOf: left.map(\.info)), let other = TimeSpent(usualOf: right.map(\.info)),
                  let first = left.first, let second = right.first else { return nil }
            let (slow, fast) = one.total > other.total ? (one, other) : (other, one)
            guard slow.total - fast.total >= Self.minimumMs, slow.total >= fast.total * Self.minimumRatio else { return nil }
            self.endpoint = endpoint
            aMs = one.total
            bMs = other.total
            callsA = left.count
            callsB = right.count
            self.a = first.id
            self.b = second.id
            cause = slow.cause(comparedWith: fast)
        }

        var difference: Double { abs(aMs - bMs) }
        var isSlowerInB: Bool { bMs > aMs }
    }
}
