import Foundation

/// Where each request sits among the ones made around the same time.
struct RequestTimeline: Equatable {

    /// Fractions of the group's length. A nil end has not finished.
    struct Bar: Equatable {
        let start: Double
        let end: Double?
    }

    struct Call: Equatable {
        let id: String
        let start: Date
        let end: Date?
    }

    /// A pause this long starts a new group.
    static let pause: TimeInterval = 1
    /// Requests that never pause still split into groups, so short ones stay visible.
    static let longestGroup: TimeInterval = 15
    /// Keeps one quick request from filling the column.
    static let shortestScale: TimeInterval = 1

    private(set) var bars: [String: Bar] = [:]

    init(_ calls: [Call]) {
        var group: [Call] = []
        var latest = Date.distantPast
        for call in calls.sorted(by: { $0.start < $1.start }) {
            if let first = group.first,
               call.start.timeIntervalSince(latest) > Self.pause
                || call.start.timeIntervalSince(first.start) > Self.longestGroup {
                add(group, latest: latest)
                group = []
                latest = .distantPast
            }
            group.append(call)
            latest = max(latest, call.start, call.end ?? call.start)
        }
        add(group, latest: latest)
    }

    private mutating func add(_ group: [Call], latest: Date) {
        guard let origin = group.first?.start else { return }
        let scale = max(latest.timeIntervalSince(origin), Self.shortestScale)
        for call in group {
            bars[call.id] = Bar(
                start: call.start.timeIntervalSince(origin) / scale,
                end: call.end.map { max($0, call.start).timeIntervalSince(origin) / scale })
        }
    }
}
