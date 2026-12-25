import CryptoKit
import Foundation
import ObjectiveC.runtime
import os

/// What happens to a request under the conditions the desktop app set.
struct SnagPlan: Equatable, Sendable {

    enum Outcome: Equatable, Sendable {
        case server
        case lost
        /// The request would have waited longer than its timeout.
        case timedOut
        /// The replayed session has no answer to the request.
        case notRecorded
        case status(Int)
        case recorded(SnagReplay.Entry)
    }

    var delayMs: Int
    var outcome: Outcome

    /// How the desktop app labels the request.
    var label: String {
        switch outcome {
        case .server: "delayed"
        case .lost, .timedOut, .status: "failed"
        case .notRecorded: "not_recorded"
        case .recorded: "replayed"
        }
    }
}

/// The conditions of each connected desktop app. Callable from any thread.
final class SnagSimulator: Sendable {

    static let shared = SnagSimulator()

    private struct Entry {
        let source: ObjectIdentifier
        let simulation: SnagSimulation
        /// Positions in the replay by request address.
        let addresses: [String: [Int]]
        var used: Set<Int> = []
    }

    private let entries = OSAllocatedUnfairLock<[Entry]>(initialState: [])

    /// Development servers on the computer, such as Metro.
    private static let localHosts: Set<String> = ["localhost", "127.0.0.1", "::1"]

    /// Replaces the conditions `source` set earlier. A replay starts from its beginning.
    func set(_ simulation: SnagSimulation, from source: ObjectIdentifier) {
        let recorded = simulation.replay?.entries ?? []
        let addresses = Dictionary(grouping: recorded.indices) { Self.address(recorded[$0].url) }
        entries.withLock { entries in
            entries.removeAll { $0.source == source }
            guard simulation.badDay != nil || simulation.replay != nil else { return }
            entries.append(Entry(source: source, simulation: simulation, addresses: addresses))
        }
    }

    func removeAll(from source: ObjectIdentifier) {
        set(SnagSimulation(), from: source)
    }

    /// Nil when the request goes to the server as usual.
    func plan(for request: URLRequest, roll: () -> Int = { Int.random(in: 0..<100) }) -> SnagPlan? {
        guard let url = request.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              !Self.localHosts.contains(url.host?.lowercased() ?? "") else { return nil }
        let number = roll()
        let method = request.httpMethod ?? "GET"
        let plan: SnagPlan? = entries.withLock { entries in
            guard let last = entries.indices.last else { return nil }
            return Self.plan(&entries[last], method: method, url: url.absoluteString, body: request.httpBody, number: number)
        }
        guard var plan else { return nil }
        let timeout = request.timeoutInterval
        let timeoutMs = timeout > 0 ? Int(min(timeout, 86_400) * 1_000) : 0
        if timeoutMs > 0, plan.delayMs > timeoutMs { plan = SnagPlan(delayMs: timeoutMs, outcome: .timedOut) }
        return plan
    }

    private static func plan(_ entry: inout Entry, method: String, url: String, body: Data?, number: Int) -> SnagPlan? {
        let badDay = entry.simulation.badDay.flatMap { day in
            day.url.map { SnagMockRule.matches(pattern: $0, url: url) } ?? true ? day : nil
        }
        let delayMs = badDay?.delayMs ?? 0
        if let badDay {
            if number < badDay.lostPercent { return SnagPlan(delayMs: delayMs, outcome: .lost) }
            if number < badDay.lostPercent + badDay.errorPercent, let code = badDay.statusCodes.randomElement() {
                return SnagPlan(delayMs: delayMs, outcome: .status(code))
            }
        }
        if let replay = entry.simulation.replay {
            if let recorded = recorded(&entry, replay, method: method, url: url, body: body) {
                return SnagPlan(delayMs: delayMs + recorded.delayMs, outcome: .recorded(recorded))
            }
            if !replay.asksServer { return SnagPlan(delayMs: delayMs, outcome: .notRecorded) }
        }
        return delayMs > 0 ? SnagPlan(delayMs: delayMs, outcome: .server) : nil
    }

    /// The next answer to this request, or the last one again when all were used. The same body comes first.
    private static func recorded(
        _ entry: inout Entry, _ replay: SnagReplay, method: String, url: String, body: Data?
    ) -> SnagReplay.Entry? {
        let sameRequest = (entry.addresses[address(url)] ?? []).filter { index in
            let candidate = replay.entries[index]
            return candidate.method.caseInsensitiveCompare(method) == .orderedSame
                && (candidate.operation.map { names($0, url: url, body: body) } ?? true)
        }
        guard !sameRequest.isEmpty else { return nil }
        let hash = body.flatMap { $0.isEmpty ? nil : sha256($0) }
        let sameBody = sameRequest.filter { replay.entries[$0].requestHash == hash }
        let choices = sameBody.isEmpty ? sameRequest : sameBody
        let used = entry.used
        guard let index = choices.first(where: { !used.contains($0) }) ?? choices.last else { return nil }
        entry.used.insert(index)
        return replay.entries[index]
    }

    /// The URL without its fragment, with its query in a fixed order.
    private static func address(_ url: String) -> String {
        let whole = url.prefix { $0 != "#" }
        let path = whole.prefix { $0 != "?" }
        return path + "?" + whole.dropFirst(path.count + 1).split(separator: "&").sorted().joined(separator: "&")
    }

    private static func names(_ operation: String, url: String, body: Data?) -> Bool {
        let word = "(?<![A-Za-z0-9_])" + NSRegularExpression.escapedPattern(for: operation) + "(?![A-Za-z0-9_])"
        return [url, body.map { String(decoding: $0, as: UTF8.self) } ?? ""].contains {
            $0.range(of: word, options: .regularExpression) != nil
        }
    }

    private static func sha256(_ body: Data) -> String {
        SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Tasks

extension SnagSimulator {

    enum Start: Equatable {
        case now
        case after(milliseconds: Int)
        /// The task already waits for its delay. The app may have suspended it since, so this resume counts too.
        case waiting(milliseconds: Int)
    }

    private final class PlanBox: NSObject {
        let plan: SnagPlan
        let startsAt: DispatchTime
        init(_ plan: SnagPlan) {
            self.plan = plan
            startsAt = .now() + .milliseconds(plan.delayMs)
        }
    }

    nonisolated(unsafe) private static var planKey: UInt8 = 0

    /// Decides once for each task, when the app first resumes it.
    func start(_ task: URLSessionTask) -> Start {
        if let box = objc_getAssociatedObject(task, &Self.planKey) as? PlanBox {
            let left = Int(box.startsAt.uptimeNanoseconds) - Int(DispatchTime.now().uptimeNanoseconds)
            return left > 0 ? .waiting(milliseconds: left / 1_000_000 + 1) : .now
        }
        guard task is URLSessionDataTask || task is URLSessionDownloadTask, !SnagSessionInjector.isInBackgroundSession(task),
              let request = SnagTaskRequest.captured(from: task),
              SnagMockTable.shared.rule(method: request.httpMethod, url: request.url?.absoluteString ?? "") == nil,
              let plan = plan(for: request) else { return .now }
        objc_setAssociatedObject(task, &Self.planKey, PlanBox(plan), .OBJC_ASSOCIATION_RETAIN)
        return plan.delayMs > 0 ? .after(milliseconds: plan.delayMs) : .now
    }

    static func plan(of task: URLSessionTask) -> SnagPlan? {
        (objc_getAssociatedObject(task, &planKey) as? PlanBox)?.plan
    }
}
