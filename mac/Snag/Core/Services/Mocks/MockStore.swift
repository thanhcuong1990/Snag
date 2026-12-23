import Foundation

/// The mock rules, newest first, and the only place that sends them to apps.
/// Rules are saved between runs but always start turned off.
@MainActor
final class MockStore: ObservableObject {

    static let shared = MockStore(
        fileURL: CaptureControl.supportDirectory.appendingPathComponent("Mocks/mocks.json"),
        send: { rules, clientKey in
            let packet = SnagPacket()
            packet.control = SnagControl(type: "mockRules", mockRules: rules)
            SnagController.shared.publisher.send(packet: packet, toClientKey: clientKey)
        })

    @Published private(set) var rules: [MockRule] = []
    /// Why the rules could not be read or saved.
    @Published private(set) var problem: String?

    var onCount: Int { rules.count(where: \.isOn) }

    /// Rules that go before the listed ones for as long as a run needs them, by client key. Never saved.
    private var temporary: [String: MockRule] = [:]

    private let fileURL: URL
    private let send: ([MockRuleMessage], String) -> Void
    /// False when the file could not be read, so saving does not replace it.
    private var canSave = true

    init(fileURL: URL, send: @escaping ([MockRuleMessage], String) -> Void) {
        self.fileURL = fileURL
        self.send = send
        load()
    }

    // MARK: - Changes

    /// Adds `rule`, or replaces the rule that has its id or answers the same requests.
    @discardableResult
    func save(_ rule: MockRule) throws(MockRule.Problem) -> MockRule {
        try rule.validate()
        var saved = rule
        var changed: Set<String?> = [rule.target.clientKey]
        if let index = rules.firstIndex(where: { $0.id == rule.id }) ?? rules.firstIndex(where: { $0.hasSameMatch(as: rule) }) {
            saved.id = rules[index].id
            changed.insert(rules[index].target.clientKey)
            rules[index] = saved
        } else {
            rules.insert(saved, at: 0)
        }
        commit(changed)
        return saved
    }

    /// Nil `id` means every rule.
    func setOn(_ isOn: Bool, id: String?) {
        var changed = Set<String?>()
        for index in rules.indices where (id == nil || rules[index].id == id) && rules[index].isOn != isOn {
            rules[index].isOn = isOn
            changed.insert(rules[index].target.clientKey)
        }
        commit(changed)
    }

    /// Nil `id` means every rule.
    func remove(id: String?) {
        let removed = rules.filter { id == nil || $0.id == id }
        rules.removeAll { id == nil || $0.id == id }
        commit(Set(removed.map(\.target.clientKey)))
    }

    /// Nil removes it.
    func setTemporary(_ rule: MockRule?, clientKey: String) {
        temporary[clientKey] = rule
        push(clientKey)
    }

    /// Sends an app that has just connected the rules that are on for it.
    func appConnected(clientKey: String) {
        guard temporary[clientKey] != nil || rules.contains(where: { $0.isOn && $0.target.clientKey == clientKey }) else { return }
        push(clientKey)
    }

    // MARK: - Sending and saving

    private func commit(_ clientKeys: Set<String?>) {
        guard !clientKeys.isEmpty else { return }
        clientKeys.compactMap { $0 }.forEach(push)
        write()
    }

    private func push(_ clientKey: String) {
        let own = rules.filter { $0.isOn && $0.target.clientKey == clientKey }
        send(((temporary[clientKey].map { [$0] } ?? []) + own).map(MockRuleMessage.init), clientKey)
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            rules = try JSONDecoder().decode([MockRule].self, from: Data(contentsOf: fileURL)).map { rule in
                var rule = rule
                rule.isOn = false
                return rule
            }
        } catch {
            canSave = false
            report("Snag could not read \(fileURL.path), so changes to mocks are not saved. \(error.localizedDescription)")
        }
    }

    private func write() {
        guard canSave else { return }
        do {
            try PrivateFolder.create(fileURL.deletingLastPathComponent())
            try JSONEncoder().encode(rules).write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            problem = nil
        } catch {
            report("Snag could not save the mocks. \(error.localizedDescription)")
        }
    }

    private func report(_ message: String) {
        problem = message
        Log.persistence.error("Mocks: \(message, privacy: .public)")
    }
}
