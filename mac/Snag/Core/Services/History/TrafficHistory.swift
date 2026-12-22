import Foundation

/// Keeps captured requests across restarts when the user turns it on.
@MainActor
final class TrafficHistory {

    static let shared = TrafficHistory()

    static let dayChoices = [1, 7, 30]
    private static let defaultDays = 7

    static var fileURL: URL {
        CaptureControl.supportDirectory.appendingPathComponent("History/traffic.sqlite")
    }

    private(set) var isOn: Bool
    private(set) var days: Int
    /// Why requests are not being kept although the setting is on.
    private(set) var problem: String?

    private let defaults = UserDefaults.standard
    private var store: TrafficStore?

    private init() {
        isOn = defaults.bool(forKey: SnagConstants.keepsTrafficKey)
        let stored = defaults.integer(forKey: SnagConstants.trafficDaysKey)
        days = Self.dayChoices.contains(stored) ? stored : Self.defaultDays
    }

    /// Loads what earlier runs kept. Call once at launch.
    func start() {
        guard isOn else { return }
        Task { await openStore() }
    }

    func turnOn() async {
        guard !isOn else { return }
        setOn(true)
        await openStore()
        guard let store else { return }
        for packet in capturedPackets {
            if let record = TrafficRecord(packet: packet) { store.record(record) }
        }
    }

    /// Deletes what was kept, then stops keeping requests.
    func turnOff() async throws {
        try await (store ?? makeStore()).erase(closing: true)
        store = nil
        problem = nil
        setOn(false)
    }

    /// Applies at once: requests older than `days` are deleted.
    func setDays(_ days: Int) async {
        guard days != self.days else { return }
        self.days = days
        defaults.set(days, forKey: SnagConstants.trafficDaysKey)
        guard isOn else { return }
        store?.flushNow()
        await openStore()
    }

    func record(_ packet: SnagPacket) {
        guard let store, let record = TrafficRecord(packet: packet) else { return }
        store.record(record)
    }

    func forget(clientKey: String) {
        store?.delete(clientKey: clientKey)
    }

    func eraseAll() async throws {
        try await store?.erase(closing: false)
    }

    func flush() {
        store?.flushNow()
    }

    // MARK: - Private

    private var capturedPackets: [SnagPacket] {
        SnagController.shared.projectControllers.flatMap(\.deviceControllers).flatMap(\.packets)
    }

    private func setOn(_ value: Bool) {
        isOn = value
        defaults.set(value, forKey: SnagConstants.keepsTrafficKey)
    }

    private func makeStore() -> TrafficStore {
        TrafficStore(url: Self.fileURL, limits: .init(maxAge: Double(days) * 86_400)) { error in
            Task { @MainActor in TrafficHistory.shared.healthChanged(error) }
        }
    }

    /// Requests that arrive while the file loads are recorded too.
    private func openStore() async {
        let store = makeStore()
        self.store = store
        do {
            let records = try await store.load()
            problem = nil
            SnagController.shared.restore(records)
        } catch {
            healthChanged(error)
        }
    }

    private func healthChanged(_ error: (any Error)?) {
        problem = error?.localizedDescription
        if let problem { Log.persistence.error("Traffic history: \(problem, privacy: .public)") }
    }
}
