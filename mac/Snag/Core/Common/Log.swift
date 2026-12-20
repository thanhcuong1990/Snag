import os

/// Unified-logging channels, one per area, so Console.app can filter by category.
enum Log {
    private static let subsystem = "com.snag"

    static let publisher = Logger(subsystem: subsystem, category: "publisher")
    static let legacyPublisher = Logger(subsystem: subsystem, category: "legacy-publisher")
    static let identity = Logger(subsystem: subsystem, category: "identity")
    static let persistence = Logger(subsystem: subsystem, category: "persistence")
}
