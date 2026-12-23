import Foundation

/// A recorded flow: what was on the app's screen, and what the app sent while it was there. Secrets are hidden in text, not in pictures.
struct FlowStory: Sendable {

    struct Frame: Identifiable, Sendable {
        /// Counts from 1.
        let id: Int
        /// On the device's clock.
        let takenAt: Date
        let image: Data
    }

    struct Item: Identifiable, Encodable, Equatable, Sendable {

        enum Kind: String, Encodable, Sendable { case request, event }

        let id: String
        let kind: Kind
        let time: Date
        /// Such as `GET /cart`, or an event's name.
        let title: String
        /// Such as `200, 120 ms`, or the service an event went to.
        let detail: String
        let failed: Bool
        let requestId: String
    }

    /// One picture, and what happened until the next one.
    struct Scene: Identifiable, Sendable {
        /// Counts from 1.
        let id: Int
        let frame: Frame
        /// How long it was on screen. Nil for the last one.
        let duration: TimeInterval?
        let items: [Item]
    }

    let app: String
    let device: String
    let startedAt: Date
    let scenes: [Scene]

    var requests: Int { scenes.reduce(0) { $0 + $1.items.count { $0.kind == .request } } }
    var events: Int { scenes.reduce(0) { $0 + $1.items.count { $0.kind == .event } } }
    var failures: Int { scenes.reduce(0) { $0 + $1.items.count(where: \.failed) } }

    /// A picture without requests that was gone sooner than this is a moment of a scroll or an animation.
    static let minimumDuration: TimeInterval = 2

    init(app: String, device: String, startedAt: Date, frames: [Frame], calls: [RunComparison.Call], rules: SecretRules) {
        self.app = app
        self.device = device
        self.startedAt = startedAt
        scenes = Self.scenes(frames, items: Self.items(calls, rules: rules))
    }

    static func scenes(_ frames: [Frame], items: [Item]) -> [Scene] {
        let frames = frames.sorted { $0.takenAt < $1.takenAt }
        var byFrame: [[Item]] = Array(repeating: [], count: frames.count)
        for item in items where !frames.isEmpty {
            // What came before the first picture belongs to it.
            byFrame[frames.lastIndex { $0.takenAt <= item.time } ?? 0].append(item)
        }
        var kept: [Int] = []
        for index in frames.indices {
            let isEdge = index == frames.startIndex || index == frames.index(before: frames.endIndex)
            let lasted = isEdge ? .infinity : frames[index + 1].takenAt.timeIntervalSince(frames[index].takenAt)
            if isEdge || !byFrame[index].isEmpty || lasted >= minimumDuration { kept.append(index) }
        }
        return kept.enumerated().map { offset, index in
            let next = offset + 1 < kept.count ? frames[kept[offset + 1]].takenAt : nil
            return Scene(id: offset + 1, frame: frames[index], duration: next?.timeIntervalSince(frames[index].takenAt), items: byFrame[index])
        }
    }

    /// Requests and analytics events, oldest first. A request that only carried events is left out, unless it failed.
    static func items(_ calls: [RunComparison.Call], rules: SecretRules) -> [Item] {
        let filter = RunFilter()
        let calls = calls.filter { filter.includes($0.info) }
        let events = AnalyticsEvent.events(in: calls, rules: rules)
        let carriers = Set(events.map(\.requestId))
        let requests = calls.compactMap { call -> Item? in
            guard let start = call.info.startDate else { return nil }
            let failed = (call.info.error != nil) || (call.info.statusCode.map { Int($0).map { $0 >= 400 } ?? true } ?? false)
            guard failed || !carriers.contains(call.id) else { return nil }
            let url = call.info.url.map { SecretMasking.maskURL($0, rules: rules) }.flatMap { URLComponents(string: $0) }
            let query = url?.query.map { "?" + $0 } ?? ""
            let time = call.info.duration.map { ", \(Int(($0 * 1_000).rounded())) ms" } ?? ""
            let status = call.info.statusCode ?? (call.info.error == nil ? "no response yet" : "failed")
            return Item(
                id: call.id, kind: .request, time: start, title: "\(call.info.requestMethod?.rawValue ?? "?") \(url?.path ?? "")\(query)",
                detail: status + time, failed: failed, requestId: call.id)
        }
        let sent = events.map {
            Item(id: $0.id, kind: .event, time: $0.time, title: $0.name, detail: $0.service, failed: $0.failed, requestId: $0.requestId)
        }
        return (requests + sent).enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
    }
}
