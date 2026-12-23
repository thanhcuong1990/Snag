import Foundation

/// The conditions each app runs under, and the only place that sends them to apps.
/// They are never saved, so an app is back to normal once Snag quits.
@MainActor
final class SimulationStore: ObservableObject {

    static let shared = SimulationStore(files: .standard) { message, clientKey in
        let packet = SnagPacket()
        packet.control = SnagControl(type: "simulation", simulation: message)
        SnagController.shared.publisher.send(packet: packet, toClientKey: clientKey)
    }

    struct Replay: Equatable {
        let session: SavedSession
        let asksServer: Bool
    }

    struct Active: Equatable {
        let target: MockRule.Target
        var badDay: BadDay?
        var replay: Replay?

        var isOn: Bool { badDay != nil || replay != nil }

        var message: SimulationMessage {
            SimulationMessage(badDay: badDay, replay: replay.map {
                ReplayMessage(id: $0.session.info.id, entries: $0.session.entries, asksServer: $0.asksServer)
            })
        }
    }

    /// By client key. Holds only apps with a condition on.
    @Published private(set) var active: [String: Active] = [:]
    /// Newest first.
    @Published private(set) var sessions: [SavedSession.Info] = []
    /// Why the saved sessions could not be read.
    @Published private(set) var problem: String?

    let files: SessionFiles
    private let send: (SimulationMessage, String) -> Void

    init(files: SessionFiles, send: @escaping (SimulationMessage, String) -> Void) {
        self.files = files
        self.send = send
        do {
            sessions = try files.list()
        } catch {
            problem = "Snag could not read the saved sessions. \(error.localizedDescription)"
            Log.persistence.error("Sessions: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Conditions

    /// Nil turns it off.
    func setBadDay(_ badDay: BadDay?, for target: MockRule.Target) throws(BadDay.Problem) {
        try badDay?.validate()
        change(target) { $0.badDay = badDay }
    }

    /// Nil turns it off. The app gets the recorded responses from the first one again.
    func setReplay(_ replay: Replay?, for target: MockRule.Target) {
        change(target) { $0.replay = replay }
    }

    func turnAllOff() {
        let keys = Array(active.keys)
        active = [:]
        keys.forEach { send(SimulationMessage(), $0) }
    }

    /// Sends an app that has just connected its conditions.
    func appConnected(clientKey: String) {
        if let entry = active[clientKey] { send(entry.message, clientKey) }
    }

    private func change(_ target: MockRule.Target, _ edit: (inout Active) -> Void) {
        guard let key = target.clientKey else { return }
        let before = active[key]
        var entry = before ?? Active(target: target)
        edit(&entry)
        guard entry != before, entry.isOn || before != nil else { return }
        active[key] = entry.isOn ? entry : nil
        send(entry.message, key)
    }

    // MARK: - Sessions

    /// Lists a session whose files were just written.
    func add(_ info: SavedSession.Info) {
        sessions.insert(info, at: 0)
    }

    /// Deletes a session and ends its replays.
    func removeSession(id: String) throws {
        for entry in active.values where entry.replay?.session.info.id == id { setReplay(nil, for: entry.target) }
        try files.remove(id)
        sessions.removeAll { $0.id == id }
    }

    nonisolated static func unsupportedMessage(_ app: String) -> String {
        "\(app) does not support this. Update its Snag SDK to a version with bad day and replay support, and check that the app does not turn mocks off."
    }
}
