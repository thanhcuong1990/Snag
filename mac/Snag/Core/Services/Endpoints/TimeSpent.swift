import Foundation

/// How long a request took and what the time was spent on, in milliseconds.
struct TimeSpent: Equatable, Sendable {

    let total: Double
    /// By phase name. A redirect goes through a phase again, which adds up. Nil when the device did not measure it.
    let phases: [String: Double]?

    static let phaseOrder = ["queued", "dns", "connect", "tls", "request", "waiting", "download"]

    /// Nil for a request whose time says nothing about the server: unfinished, or answered by a cache or by Snag.
    init?(_ info: SnagRequestInfo) {
        guard let duration = info.duration, !info.isSimulated,
              info.timing?.contains(where: { $0.fromCache == true }) != true else { return nil }
        total = Self.rounded(duration * 1_000)
        phases = info.timing.map { timing in
            timing.flatMap(\.phases).reduce(into: [:]) { $0[$1.name, default: 0] += $1.milliseconds }.mapValues(Self.rounded)
        }
    }

    /// Dates hold less than a microsecond exactly.
    private static func rounded(_ milliseconds: Double) -> Double { (milliseconds * 100).rounded() / 100 }

    /// The median of the requests that worked, or nil when there is none.
    init?(usualOf infos: [SnagRequestInfo]) {
        let times = infos.filter(\.succeeded).compactMap(TimeSpent.init)
        guard let total = Self.median(times.map(\.total)) else { return nil }
        self.total = total
        let measured = times.compactMap(\.phases)
        let names = Set(measured.flatMap(\.keys))
        phases = measured.isEmpty ? nil : names.reduce(into: [:]) { result, name in
            result[name] = Self.median(measured.map { $0[name] ?? 0 })
        }
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    // MARK: - Why it took longer

    enum Part: String, CaseIterable, Encodable, Sendable {
        case queued, connection, request, server, download

        fileprivate var phases: [String] {
            switch self {
            case .queued: ["queued"]
            case .connection: ["dns", "connect", "tls"]
            case .request: ["request"]
            case .server: ["waiting"]
            case .download: ["download"]
            }
        }
    }

    struct Cause: Encodable, Equatable, Sendable {
        let part: Part
        let extraMs: Double
        /// The other request used a connection that was already open.
        var isNewConnection = false

        /// `translate` turns the English format into the reader's language.
        func text(_ translate: (String) -> String = { $0 }) -> String {
            let format = switch part {
            case .queued: "it waited %@ longer on the device before it was sent"
            case .connection: isNewConnection ? "opening a new connection took %@" : "connecting took %@ longer"
            case .request: "sending it took %@ longer"
            case .server: "the server took %@ longer to answer"
            case .download: "the download took %@ longer"
            }
            return String(format: translate(format), RequestTiming.format(extraMs))
        }
    }

    /// What most of the extra time compared with `faster` went to. Nil when it is spread, or was not measured.
    func cause(comparedWith faster: TimeSpent) -> Cause? {
        guard let phases, let usual = faster.phases, total > faster.total else { return nil }
        let extras = Part.allCases.map { part in
            let time = { (times: [String: Double]) in part.phases.reduce(0) { $0 + (times[$1] ?? 0) } }
            return Cause(part: part, extraMs: Self.rounded(time(phases) - time(usual)),
                         isNewConnection: part == .connection && time(usual) < 1)
        }
        guard let largest = extras.max(by: { $0.extraMs < $1.extraMs }), largest.extraMs >= (total - faster.total) / 2 else { return nil }
        return largest
    }
}

/// How much slower a request was than the same endpoint usually is.
struct Slowdown: Equatable, Sendable {

    /// Fewer earlier successes than this say nothing about what is usual.
    static let minimumForUsual = 3

    let times: Double
    let usualMs: Double
    let cause: TimeSpent.Cause?

    /// Nil when the difference is not worth noticing.
    init?(of info: SnagRequestInfo, earlier: [SnagRequestInfo]) {
        guard info.succeeded, let time = TimeSpent(info), let usual = Self.usual(earlier),
              usual.total > 0, time.total >= usual.total * 2, time.total - usual.total >= 100 else { return nil }
        times = time.total / usual.total
        usualMs = usual.total
        cause = time.cause(comparedWith: usual)
    }

    static func usual(_ earlier: [SnagRequestInfo]) -> TimeSpent? {
        earlier.count { $0.succeeded && TimeSpent($0) != nil } >= minimumForUsual ? TimeSpent(usualOf: earlier) : nil
    }

    /// `3.2× slower than usual (200 ms): the server took 600 ms longer to answer`
    var text: String {
        let figure = String(format: times < 10 ? "%.1f" : "%.0f", times)
        return "\(figure)× slower than usual (\(RequestTiming.format(usualMs)))" + (cause.map { ": \($0.text())" } ?? "")
    }
}
