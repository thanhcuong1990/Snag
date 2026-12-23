import Foundation

/// Answers one endpoint of an app with a changed response, another change each time the app asks,
/// and notes which changes stopped the app. One run at a time.
@MainActor
final class BreakRun: ObservableObject {

    /// Android keeps a crashed app connected while it shows its crash message, so the end can come after the settle time.
    nonisolated static let lateCrash = Duration.seconds(15)

    /// Holds the answer back, so the request reaches Snag before the answer can crash the app.
    nonisolated static let answerDelayMs = 300

    static let shared = BreakRun { rule, clientKey in
        MockStore.shared.setTemporary(rule, clientKey: clientKey)
    }

    enum Outcome: String, Codable, Sendable {
        /// The app was still running after the settle time.
        case survived
        /// The app disconnected right after it asked, and has not come back.
        case stopped
        /// The app disconnected and came back as a new start.
        case crashed
        /// Someone looked at the app and reported a problem.
        case wrong

        var isProblem: Bool { self != .survived }
    }

    struct Result: Equatable, Sendable {
        var outcome: Outcome
        /// How often the app asked for this response, so a retry loop shows.
        var requests: Int
        var requestId: String?
        var note: String?
    }

    enum Phase: String, Codable, Sendable {
        case idle
        /// The next change is ready, and the app has to ask for it.
        case waiting
        /// The app got a change, and Snag looks whether it keeps running.
        case watching
        /// The app is gone. The run goes on once it is open again.
        case reopen
        case finished, ended
    }

    struct Source: Sendable {
        let packetId: String
        let endpoint: RunComparison.Endpoint
        /// The captured response, whose body each change replaces.
        let rule: MockRule
        let value: JSONValue
    }

    struct Problem: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var source: Source?
    @Published private(set) var cases: [BreakCase] = []
    @Published private(set) var results: [Int: Result] = [:]
    /// The change the app gets next, or is being watched with.
    @Published private(set) var current = 0
    /// Changes left out because of the limit.
    @Published private(set) var omitted = 0

    nonisolated static let defaultLimit = 40
    nonisolated static let maxLimit = 500
    nonisolated static let maxBodyBytes = 2 * 1_048_576
    nonisolated static let settleRange = 1...30
    nonisolated static let defaultSettleSeconds = 3

    private let setRule: (MockRule?, String) -> Void
    private var clientKey = ""
    private var settle: Duration = .seconds(defaultSettleSeconds)
    private var launchId: String?
    private var isConnected = false
    /// The rule the app has now. A late answer to an earlier one does not count.
    private var ruleId: String?
    private var asked: Set<String> = []
    /// A change that seemed to stop the app, until its next connection tells.
    private var suspect: Int?
    /// The change that last seemed fine, and when.
    private var lastSettled: (index: Int, time: ContinuousClock.Instant)?
    private var preparing: Task<Void, Never>?
    private var watching: Task<Void, Never>?

    init(setRule: @escaping (MockRule?, String) -> Void) {
        self.setRule = setRule
    }

    var isOn: Bool { [.waiting, .watching, .reopen].contains(phase) }
    var problems: [BreakCase] { cases.filter { results[$0.id]?.outcome.isProblem == true } }

    // MARK: - Source

    /// What a run can change in the response to `packet`, or why it cannot.
    static func source(of packet: SnagPacket) throws(Problem) -> Source {
        guard let info = packet.requestInfo else { throw Problem(message: "This is not a request.") }
        guard !info.isResponseBodyIncomplete else { throw Problem(message: "Snag did not capture all of this response.") }
        guard info.responseDataByteCount <= maxBodyBytes else {
            throw Problem(message: "The response is larger than \(maxBodyBytes / 1_048_576) MB.")
        }
        let endpoint = RunComparison.Endpoint(info)
        guard endpoint.path.split(separator: "/").last?.lowercased() != "graphql" else {
            throw Problem(message: "GraphQL requests share one URL, so changing one response would change all of them.")
        }
        var rule: MockRule
        do { rule = try MockRule.copying(packet) } catch { throw Problem(message: error.message) }
        rule.url = String(rule.url.prefix { $0 != "?" })
        guard (200..<300).contains(rule.statusCode), let value = JSONValue(data: rule.body) else {
            throw Problem(message: "Choose a successful request with a JSON response.")
        }
        return Source(packetId: packet.id, endpoint: endpoint, rule: rule, value: value)
    }

    // MARK: - Running

    /// `launchId` is the app's running start, and nil when its SDK does not say.
    func start(
        _ source: Source, cases all: [BreakCase], limit: Int = defaultLimit, settle: Duration = .seconds(defaultSettleSeconds),
        isConnected: Bool, launchId: String?
    ) throws(Problem) {
        guard let key = source.rule.target.clientKey else { throw Problem(message: "This request does not say which app sent it.") }
        guard !all.isEmpty else { throw Problem(message: "No field of this response fits the kinds of change you chose.") }
        stop()
        (self.source, clientKey, self.settle, self.isConnected, self.launchId) = (source, key, settle, isConnected, launchId)
        cases = Array(all.prefix(limit))
        omitted = all.count - cases.count
        results = [:]
        suspect = nil
        lastSettled = nil
        serve(0)
    }

    /// The app gets the server's responses again. The results stay.
    func stop() {
        suspect = nil
        guard isOn else { return }
        withdraw()
        phase = .ended
    }

    /// Moves on without a result for the change the app gets now.
    func skip() {
        guard phase == .waiting || phase == .watching else { return }
        serve(current + 1)
    }

    /// Notes a problem someone saw, with the change the app got last unless `id` says another.
    func mark(_ id: Int? = nil, note: String?) throws(Problem) {
        let last = phase == .watching ? current : results.keys.max()
        guard let id = id ?? last, cases.indices.contains(id), results[id] != nil || (id == current && phase == .watching) else {
            throw Problem(message: "The app has not received that change yet.")
        }
        var result = results[id] ?? Result(outcome: .wrong, requests: asked.count, requestId: asked.first)
        if !result.outcome.isProblem { result.outcome = .wrong }
        result.note = note
        results[id] = result
    }

    /// Makes the change on another thread, because a body can hold thousands of values.
    private func serve(_ index: Int) {
        preparing?.cancel()
        watching?.cancel()
        asked = []
        ruleId = nil
        guard let source, cases.indices.contains(index) else {
            withdraw()
            phase = .finished
            return
        }
        current = index
        phase = suspect == nil && isConnected ? .waiting : .reopen
        let next = cases[index]
        preparing = Task {
            let body = await Task.detached(priority: .userInitiated) { next.body(from: source.value) }.value
            guard !Task.isCancelled else { return }
            var rule = source.rule
            rule.id = "break-\(UUID().uuidString)"
            rule.body = body
            rule.delayMs = Self.answerDelayMs
            rule.isOn = true
            ruleId = rule.id
            setRule(rule, clientKey)
        }
    }

    private func withdraw() {
        preparing?.cancel()
        watching?.cancel()
        ruleId = nil
        setRule(nil, clientKey)
    }

    // MARK: - What the app does

    func record(_ packet: SnagPacket) {
        guard phase == .waiting || phase == .watching, let ruleId, let info = packet.requestInfo, packet.clientKey == clientKey else { return }
        if info.mockId == ruleId {
            asked.insert(packet.id)
            if info.endDate != nil, phase == .waiting { watch() }
        } else if info.endDate == nil, info.mockId == nil, info.statusCode.flatMap({ Int($0) }) == nil, matches(info) {
            // A crash can come before the app reports the mocked answer, so the question alone counts.
            asked.insert(packet.id)
        } else {
            // It got the server's answer after all.
            asked.remove(packet.id)
        }
    }

    private func matches(_ info: SnagRequestInfo) -> Bool {
        guard let rule = source?.rule, let url = info.url else { return false }
        return info.requestMethod?.rawValue == rule.method
            && url.prefix { $0 != "?" && $0 != "#" }.lowercased() == rule.url.lowercased()
    }

    private func watch() {
        phase = .watching
        let index = current
        watching = Task {
            guard (try? await Task.sleep(for: settle)) != nil, phase == .watching, index == current else { return }
            settled(index)
        }
    }

    private func settled(_ index: Int) {
        note(index, .survived)
        lastSettled = (index, .now)
        serve(index + 1)
    }

    private func note(_ index: Int, _ outcome: Outcome) {
        let marked = results[index]
        results[index] = Result(
            outcome: marked?.outcome == .wrong && outcome == .survived ? .wrong : outcome,
            requests: asked.count, requestId: asked.first, note: marked?.note)
    }

    func connectionsChanged(_ clientKeys: Set<String>) {
        guard isOn || phase == .finished else { return }
        let connected = clientKeys.contains(clientKey)
        guard connected != isConnected else { return }
        isConnected = connected
        guard !connected else { return }
        if !asked.isEmpty, suspect == nil {
            note(current, .stopped)
            suspect = current
            serve(current + 1)
            return
        }
        if suspect == nil, let last = lastSettled, last.time.duration(to: .now) < Self.lateCrash, results[last.index]?.outcome == .survived {
            results[last.index]?.outcome = .stopped
            suspect = last.index
        }
        if isOn { phase = .reopen }
    }

    /// The app is back, as the same start after a lost connection or as a new one.
    func appConnected(clientKey: String, launchId: String?) {
        // The last change can stop the app too, and then it comes back after the end.
        guard isOn || suspect != nil, clientKey == self.clientKey else { return }
        let isSameStart = launchId != nil && launchId == self.launchId
        self.launchId = launchId
        isConnected = true
        guard let index = suspect else {
            if phase == .reopen { phase = .waiting }
            return
        }
        suspect = nil
        if isSameStart {
            // Only the connection was lost, so this change has to be tried again.
            results[index] = nil
            serve(index)
        } else {
            if launchId != nil { results[index]?.outcome = .crashed }
            if phase == .reopen { phase = .waiting }
        }
    }
}
