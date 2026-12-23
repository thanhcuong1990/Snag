import Foundation

/// How the analytics events of two runs of the same flow differ, such as in the old and the new version of an app.
struct EventComparison: Encodable, Equatable, Sendable {

    typealias Difference = RequestComparison.Difference

    /// An event the two runs did not send equally often, with the ids of its requests.
    struct Tally: Encodable, Equatable, Sendable {
        let name: String
        let service: String
        let a: [String]
        let b: [String]
    }

    /// The same difference in several events, listed once.
    struct Repeated: Encodable, Equatable, Sendable {
        let difference: Difference
        let events: Int
    }

    struct Pair: Encodable, Equatable, Sendable {
        let name: String
        let service: String
        /// The ids of the requests that carried the events.
        let a: String
        let b: String
        let differences: [Difference]
    }

    let onlyInA: [Tally]
    let onlyInB: [Tally]
    let differentCounts: [Tally]
    let repeated: [Repeated]
    let changed: [Pair]
    /// Pairs with no difference besides the repeated ones.
    let matching: Int
    /// Differences left out because the values change on every run.
    let ignored: Int

    /// Set when only one run has events: the other app may send its own where Snag cannot see them.
    let runWithoutEvents: String?

    /// English, and the key of its translation.
    static let noEventsWarning = "Snag saw no events from run %@. Its app may send them through a network client that Snag is not added to, or in a private format. Check the app before you call them missing."

    var isIdentical: Bool {
        onlyInA.isEmpty && onlyInB.isEmpty && differentCounts.isEmpty && repeated.isEmpty && changed.isEmpty
    }

    /// Larger groups pair in order, because comparing every event with every other takes too long.
    private static let maxCompared = 20

    private struct Key: Hashable {
        let name: String
        let service: String
    }

    /// `showsIgnored` also reports values that change on every run.
    init(a: [AnalyticsEvent], b: [AnalyticsEvent], rules: SecretRules, showsIgnored: Bool = false) {
        var order: [Key] = [], left: [Key: [AnalyticsEvent]] = [:], right: [Key: [AnalyticsEvent]] = [:]
        for (index, event) in (a + b).enumerated() {
            let key = Key(name: event.name, service: event.service)
            if left[key] == nil, right[key] == nil { order.append(key) }
            if index < a.count { left[key, default: []].append(event) } else { right[key, default: []].append(event) }
        }

        var pairs: [(key: Key, a: AnalyticsEvent, b: AnalyticsEvent, differences: [Difference])] = []
        var ignored = 0
        for key in order {
            for (one, other) in Self.pairs(left[key] ?? [], right[key] ?? [], rules: rules) {
                let found = Self.differences(one, other)
                let kept = showsIgnored ? found : found.filter { !Self.isNoise($0, rules: rules) }
                ignored += found.count - kept.count
                pairs.append((key, one, other, kept))
            }
        }

        let counts = Dictionary(pairs.flatMap(\.differences).map { (Self.identity($0), 1) }, uniquingKeysWith: +)
        var listed = Set<[String?]>()
        var repeated: [Repeated] = []
        var changed: [Pair] = []
        for pair in pairs {
            var own: [Difference] = []
            for difference in pair.differences {
                let identity = Self.identity(difference)
                guard let count = counts[identity], count >= RunComparison.minimumRepeats else {
                    own.append(difference)
                    continue
                }
                if listed.insert(identity).inserted { repeated.append(Repeated(difference: difference, events: count)) }
            }
            if !own.isEmpty {
                changed.append(Pair(
                    name: pair.key.name, service: pair.key.service, a: pair.a.requestId, b: pair.b.requestId, differences: own))
            }
        }

        let tallies = order.map { key in
            Tally(name: key.name, service: key.service, a: (left[key] ?? []).map(\.requestId), b: (right[key] ?? []).map(\.requestId))
        }
        onlyInA = tallies.filter(\.b.isEmpty)
        onlyInB = tallies.filter(\.a.isEmpty)
        differentCounts = tallies.filter { !$0.a.isEmpty && !$0.b.isEmpty && $0.a.count != $0.b.count }
        runWithoutEvents = a.isEmpty == b.isEmpty ? nil : a.isEmpty ? "A" : "B"
        self.repeated = repeated.sorted { $0.events > $1.events }
        self.changed = changed
        matching = pairs.count - changed.count
        self.ignored = ignored
    }

    // MARK: - Pairs

    /// Pairs the most similar events first.
    private static func pairs(
        _ a: [AnalyticsEvent], _ b: [AnalyticsEvent], rules: SecretRules
    ) -> [(AnalyticsEvent, AnalyticsEvent)] {
        guard a.count > 1 || b.count > 1, a.count <= maxCompared, b.count <= maxCompared else { return Array(zip(a, b)) }
        var scores: [(count: Int, distance: Int, a: Int, b: Int)] = []
        for (i, one) in a.enumerated() {
            for (j, other) in b.enumerated() {
                scores.append((differences(one, other).count { !isNoise($0, rules: rules) }, abs(i - j), i, j))
            }
        }
        var usedA = Set<Int>(), usedB = Set<Int>(), found: [(Int, Int)] = []
        for score in scores.sorted(by: { ($0.count, $0.distance, $0.a, $0.b) < ($1.count, $1.distance, $1.a, $1.b) })
        where !usedA.contains(score.a) && !usedB.contains(score.b) {
            usedA.insert(score.a)
            usedB.insert(score.b)
            found.append((score.a, score.b))
        }
        return found.sorted { $0.0 < $1.0 }.map { (a[$0.0], b[$0.1]) }
    }

    private static func differences(_ a: AnalyticsEvent, _ b: AnalyticsEvent) -> [Difference] {
        let left = values(a), right = values(b)
        return Set(left.keys).union(right.keys).sorted().compactMap { name in
            switch (left[name], right[name]) {
            case let (one?, other?): one == other ? nil : Difference(kind: .changed, path: name, a: one, b: other)
            case let (one?, nil): Difference(kind: .onlyInA, path: name, a: one, b: nil)
            case let (nil, other): Difference(kind: .onlyInB, path: name, a: nil, b: other)
            }
        }
    }

    private static func values(_ event: AnalyticsEvent) -> [String: String] {
        Dictionary(event.properties.map { ($0.name, $0.json) }, uniquingKeysWith: { $1 })
    }

    private static func isNoise(_ difference: Difference, rules: SecretRules) -> Bool {
        // A property that one run lacks is always worth reporting.
        guard difference.kind == .changed, let a = difference.a, let b = difference.b else { return false }
        // So is one that is text in one run and a number in the other.
        guard a.hasPrefix("\"") == b.hasPrefix("\"") else { return false }
        return rules.isSecret(difference.path.split(separator: ".").last.map(String.init) ?? difference.path)
            || RunNoise.changesOnEveryRun(a, b)
    }

    /// A property only one run sends is the same difference whatever its value is.
    private static func identity(_ difference: Difference) -> [String?] {
        let hasValue = difference.kind == .changed
        return [difference.kind.rawValue, difference.path, hasValue ? difference.a : nil, hasValue ? difference.b : nil]
    }
}

extension EventComparison {

    /// The comparison as Markdown to paste into a chat or a ticket.
    func markdown(a: RunComparison.Side, b: RunComparison.Side) -> String {
        var lines = ["## Analytics comparison", ""]
        for (name, side) in [("A", a), ("B", b)] {
            lines.append("- \(name): \(side.source), \(side.requests) \(side.requests == 1 ? "event" : "events")")
        }
        if isIdentical { lines += ["", "Both runs sent the same events."] }
        if let runWithoutEvents { lines += ["", String(format: Self.noEventsWarning, runWithoutEvents)] }
        func name(_ name: String, _ service: String) -> String { RequestComparison.code(name) + " (\(service))" }
        func section(_ title: String, _ rows: [String]) {
            if !rows.isEmpty { lines += ["", "### \(title)", ""] + rows }
        }
        section("Only in A", onlyInA.map { "- \(name($0.name, $0.service)), \($0.a.count)×" })
        section("Only in B", onlyInB.map { "- \(name($0.name, $0.service)), \($0.b.count)×" })
        section("Sent a different number of times", differentCounts.map {
            "- \(name($0.name, $0.service)): A \($0.a.count)×, B \($0.b.count)×"
        })
        section("Different in several events", repeated.map { "\(RequestComparison.line($0.difference)) (\($0.events) events)" })
        section("Different properties", changed.flatMap { pair in
            ["- \(name(pair.name, pair.service))"] + pair.differences.map { "  \(RequestComparison.line($0))" }
                + ["  - A \(RequestLink.url(for: pair.a).absoluteString), B \(RequestLink.url(for: pair.b).absoluteString)"]
        })
        if ignored > 0 { lines += ["", "Left out: \(ignored) differences in values that change on every run, such as times and random ids."] }
        return lines.joined(separator: "\n") + "\n"
    }
}
