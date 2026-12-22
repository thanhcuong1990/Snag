import Foundation
import os

/// The mock rules of each connected desktop app. Callable from any thread.
final class SnagMockTable: Sendable {

    static let shared = SnagMockTable()

    private let rules = OSAllocatedUnfairLock<[(source: ObjectIdentifier, rules: [SnagMockRule])]>(initialState: [])

    /// Replaces the rules `source` set earlier.
    func set(_ newRules: [SnagMockRule], from source: ObjectIdentifier) {
        rules.withLock { entries in
            entries.removeAll { $0.source == source }
            if !newRules.isEmpty { entries.append((source, newRules)) }
        }
    }

    func removeAll(from source: ObjectIdentifier) {
        set([], from: source)
    }

    /// The first rule that matches.
    func rule(method: String?, url: String) -> SnagMockRule? {
        let current = rules.withLock { $0 }
        for entry in current {
            if let rule = entry.rules.first(where: { $0.matches(method: method, url: url) }) { return rule }
        }
        return nil
    }
}
