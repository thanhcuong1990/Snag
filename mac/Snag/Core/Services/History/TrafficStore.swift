import Foundation

/// Keeps captured requests in a SQLite file that only the user can read.
/// Writes are batched for `flushDelay`, so a crash loses at most the last second.
actor TrafficStore {

    struct Limits: Equatable, Sendable {
        var maxAge: TimeInterval
        var maxRequestsPerApp = 2_000
        var maxBytes = 200 * 1_048_576
    }

    nonisolated let queue = DispatchSerialQueue(label: "com.snag.history", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private static let flushDelay: TimeInterval = 1
    private static let pruneInterval: TimeInterval = 600

    private let url: URL
    private var damagedURL: URL { url.deletingPathExtension().appendingPathExtension("damaged.sqlite") }
    private let limits: Limits
    private let onHealthChange: @Sendable ((any Error)?) -> Void
    private var isFailing = false
    private var database: SQLiteDatabase?
    private var pending: [String: TrafficRecord] = [:]
    private var isFlushScheduled = false
    private var isClosed = false
    private var savedIcons: [String: String] = [:]
    private var lastPrune = Date.distantPast

    /// `onHealthChange` runs on `queue` with the error when background writes start failing, and with nil
    /// when they work again. Requests that could not be written are retried with the next one.
    init(url: URL, limits: Limits, onHealthChange: @escaping @Sendable ((any Error)?) -> Void) {
        self.url = url
        self.limits = limits
        self.onHealthChange = onHealthChange
    }

    // MARK: - Entry points

    /// Later records with the same id replace the earlier one and keep its arrival time.
    nonisolated func record(_ record: TrafficRecord) {
        enqueue { store in
            guard !store.isClosed else { return }
            var record = record
            if let earlier = store.pending[record.id] { record.receivedAt = earlier.receivedAt }
            store.pending[record.id] = record
            store.scheduleFlush()
        }
    }

    nonisolated func delete(clientKey: String) {
        enqueue { store in
            store.pending = store.pending.filter { $0.value.clientKey != clientKey }
            store.attempt { try store.open().run("DELETE FROM requests WHERE client_key = ?", [.text(clientKey)]) }
        }
    }

    /// Requests within the limits, oldest first.
    func load(now: Date = Date()) throws -> [TrafficRecord] {
        let database = try open()
        try flush()
        try prune(now: now)
        var icons: [String: String] = [:]
        try database.query("SELECT bundle_id, icon FROM apps") { row in
            if let bundle = row.text(0) { icons[bundle] = row.text(1) }
        }
        savedIcons = icons
        let decoder = JSONDecoder()
        var records: [TrafficRecord] = []
        try database.query("SELECT id, client_key, received, source, info FROM requests ORDER BY received") { row in
            guard let id = row.text(0), let clientKey = row.text(1) else { return }
            let source: TrafficRecord.Source
            let info: SnagRequestInfo
            do {
                source = try decoder.decode(TrafficRecord.Source.self, from: row.data(3))
                info = try decoder.decode(SnagRequestInfo.self, from: row.data(4))
            } catch {
                Log.persistence.error("Skipping an unreadable request in the history: \(String(describing: error), privacy: .public)")
                return
            }
            records.append(TrafficRecord(
                id: id, clientKey: clientKey, receivedAt: Date(timeIntervalSinceReferenceDate: row.number(2)),
                source: source, appIcon: source.bundleId.flatMap { icons[$0] }, info: info))
        }
        return records
    }

    /// Writes what is pending before the caller continues. For use when the app quits.
    nonisolated func flushNow() {
        queue.sync {
            assumeIsolated { store in store.attempt { try store.flush() } }
        }
    }

    /// Deletes the files. A closed store ignores later records.
    func erase(closing: Bool) throws {
        pending = [:]
        savedIcons = [:]
        database = nil
        isClosed = closing
        for path in [url.path, url.path + "-journal", damagedURL.path] where FileManager.default.fileExists(atPath: path) {
            try FileManager.default.removeItem(atPath: path)
        }
    }

    /// Moves a damaged file away, replacing one moved earlier, so the next write starts a new file.
    /// Returns where the damaged file is now.
    func setAsideDamagedFile() throws -> URL {
        database = nil
        savedIcons = [:]
        let aside = damagedURL
        let manager = FileManager.default
        if manager.fileExists(atPath: aside.path) { try manager.removeItem(at: aside) }
        try manager.moveItem(at: url, to: aside)
        // A journal left behind would be played into the new file.
        let journal = url.path + "-journal"
        if manager.fileExists(atPath: journal) { try manager.removeItem(atPath: journal) }
        return aside
    }

    private nonisolated func enqueue(_ work: @escaping @Sendable (isolated TrafficStore) -> Void) {
        queue.async { self.assumeIsolated(work) }
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
            if isFailing { onHealthChange(nil) }
            isFailing = false
        } catch {
            if !isFailing { onHealthChange(error) }
            isFailing = true
        }
    }

    // MARK: - Writing

    private func scheduleFlush() {
        guard !isFlushScheduled else { return }
        isFlushScheduled = true
        queue.asyncAfter(deadline: .now() + Self.flushDelay) { [weak self] in
            self?.assumeIsolated { store in
                store.isFlushScheduled = false
                store.attempt {
                    try store.flush()
                    if Date().timeIntervalSince(store.lastPrune) > Self.pruneInterval { try store.prune(now: Date()) }
                }
            }
        }
    }

    private func flush() throws {
        guard !pending.isEmpty else { return }
        let database = try open()
        let encoder = JSONEncoder()
        try database.transaction {
            for record in pending.values {
                let info = try encoder.encode(record.info)
                try database.run("""
                    INSERT INTO requests (id, client_key, received, source, info, bytes) VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT (id) DO UPDATE SET source = excluded.source, info = excluded.info, bytes = excluded.bytes
                    """, [
                        .text(record.id), .text(record.clientKey), .number(record.receivedAt.timeIntervalSinceReferenceDate),
                        .blob(try encoder.encode(record.source)), .blob(info), .integer(info.count),
                    ])
                if let bundle = record.source.bundleId, let icon = record.appIcon, savedIcons[bundle] != icon {
                    try database.run(
                        "INSERT OR REPLACE INTO apps (bundle_id, icon) VALUES (?, ?)", [.text(bundle), .text(icon)])
                    savedIcons[bundle] = icon
                }
            }
        }
        pending = [:]
    }

    private func prune(now: Date) throws {
        let database = try open()
        lastPrune = now
        try database.transaction {
            try database.run("DELETE FROM requests WHERE received < ?",
                             [.number(now.addingTimeInterval(-limits.maxAge).timeIntervalSinceReferenceDate)])
            try database.run("""
                DELETE FROM requests WHERE id IN (SELECT id FROM (
                    SELECT id, ROW_NUMBER() OVER (PARTITION BY client_key ORDER BY received DESC) AS place,
                           SUM(bytes) OVER (ORDER BY received DESC, id) AS total FROM requests)
                WHERE place > ? OR total > ?)
                """, [.integer(limits.maxRequestsPerApp), .integer(limits.maxBytes)])
        }
        try database.execute("PRAGMA incremental_vacuum")
    }

    // MARK: - Opening

    private func open() throws -> SQLiteDatabase {
        if let database { return database }
        guard !isClosed else { throw SQLiteError(message: "The history was turned off.") }
        try PrivateFolder.create(url.deletingLastPathComponent())
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw SQLiteError(message: "Cannot create \(url.path)")
            }
        }
        let database = try SQLiteDatabase(url: url)
        // secure_delete overwrites removed rows, so a cleared token does not stay in the file.
        // fullfsync makes the disk store each step in order; without it a power cut can damage the file.
        try database.execute("""
            PRAGMA auto_vacuum = INCREMENTAL;
            PRAGMA secure_delete = ON;
            PRAGMA fullfsync = ON;
            PRAGMA journal_mode = DELETE;
            CREATE TABLE IF NOT EXISTS requests (
                id TEXT PRIMARY KEY, client_key TEXT NOT NULL, received REAL NOT NULL,
                source BLOB NOT NULL, info BLOB NOT NULL, bytes INTEGER NOT NULL);
            CREATE INDEX IF NOT EXISTS requests_by_client ON requests (client_key, received);
            CREATE TABLE IF NOT EXISTS apps (bundle_id TEXT PRIMARY KEY, icon TEXT NOT NULL);
            """)
        self.database = database
        return database
    }
}
