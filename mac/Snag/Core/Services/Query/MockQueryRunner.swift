import Foundation

/// Runs mock queries against the store and the apps Snag has seen.
@MainActor
struct MockQueryRunner {

    /// An app on a device that a rule can target.
    struct Client {
        let target: MockRule.Target
        /// Nil when the app has not connected since Snag started.
        let supportsMocks: Bool?
    }

    let store: MockStore
    let clients: [Client]
    let packet: (String) -> SnagPacket?
    let secrets: SecretRules

    static func live() -> MockQueryRunner {
        let controller = SnagController.shared
        return MockQueryRunner(
            store: .shared,
            clients: controller.projectControllers.flatMap { project in
                project.deviceControllers.compactMap { device in
                    guard let bundleId = project.bundleId, let deviceId = device.deviceId else { return nil }
                    let target = MockRule.Target(
                        bundleId: bundleId, deviceId: deviceId,
                        appName: project.projectName, deviceName: device.deviceName)
                    return Client(target: target, supportsMocks: device.supportsMocks)
                }
            },
            packet: { id in
                for device in controller.projectControllers.flatMap(\.deviceControllers) {
                    if let packet = device.packets.last(where: { $0.id == id }) { return packet }
                }
                return nil
            },
            secrets: SecretVisibility.shared.rules)
    }

    /// The rules the query listed, added or changed. A removal returns the rules that are left.
    func run(_ query: MockQuery) throws(QueryError) -> [MockRow] {
        switch query {
        case .list:
            return store.rules.map(row)
        case .add(let new):
            return [row(try add(new))]
        case .set(let id, let isOn):
            try requireRule(id)
            store.setOn(isOn, id: id)
            return store.rules.filter { id == nil || $0.id == id }.map(row)
        case .remove(let id):
            try requireRule(id)
            store.remove(id: id)
            return store.rules.map(row)
        }
    }

    private func requireRule(_ id: String?) throws(QueryError) {
        guard let id, !store.rules.contains(where: { $0.id == id }) else { return }
        throw .notFound("No mock has id “\(id)”.")
    }

    private func add(_ new: MockQuery.New) throws(QueryError) -> MockRule {
        var rule: MockRule
        if let from = new.from {
            guard let source = packet(from) else { throw .notFound("No captured request has id “\(from)”.") }
            if new.statusCode == nil, Int(source.requestInfo?.statusCode ?? "") == nil {
                throw .badRequest("Request “\(from)” has no response to copy. Pass the status to return.")
            }
            if new.body == nil, source.requestInfo?.isResponseBodyIncomplete == true {
                throw .badRequest("Snag did not capture all of that response’s body. Pass the body to return.")
            }
            do {
                rule = try MockRule.copying(source)
            } catch {
                throw .badRequest(error.message)
            }
        } else if let bundle = new.bundle, let url = new.url {
            rule = MockRule(target: try target(bundle: bundle, device: new.device), url: url)
        } else {
            throw .badRequest("“mock_add” needs “from” with a request id, or both “bundle” and “url”.")
        }
        if new.from != nil, new.bundle != nil || new.device != nil {
            rule.target = try target(bundle: new.bundle ?? rule.target.bundleId, device: new.device ?? rule.target.deviceId)
        }
        if let url = new.url { rule.url = url }
        if let method = new.method { rule.method = method == "ANY" ? nil : method }
        if let statusCode = new.statusCode { rule.statusCode = statusCode }
        if let delayMs = new.delayMs { rule.delayMs = delayMs }
        if let body = new.body { rule.body = Data(body.utf8) }
        for (name, value) in new.headers {
            rule.headers = rule.headers.filter { $0.key.lowercased() != name.lowercased() }
            rule.headers[name] = value
        }
        rule.fillContentType()

        if client(of: rule)?.supportsMocks == false {
            throw .badRequest(MockRule.unsupportedMessage(rule.target.appName ?? rule.target.bundleId))
        }
        do {
            return try store.save(rule)
        } catch {
            throw .badRequest(error.message)
        }
    }

    private func client(of rule: MockRule) -> Client? {
        clients.first { $0.target.clientKey == rule.target.clientKey }
    }

    private func target(bundle: String, device: String?) throws(QueryError) -> MockRule.Target {
        let running = clients.map(\.target).filter { $0.bundleId.caseInsensitiveCompare(bundle) == .orderedSame }
        guard !running.isEmpty else {
            throw .notFound("Snag has not seen an app with id “\(bundle)”. Open it on the device and try again.")
        }
        let matches = running.filter { target in
            device == nil || target.deviceName == device || target.deviceId.caseInsensitiveCompare(device ?? "") == .orderedSame
        }
        let names = running.map { "\($0.deviceName ?? "unnamed") [\($0.deviceId)]" }.joined(separator: ", ")
        guard let match = matches.first else {
            throw .notFound("“\(bundle)” is not on a device called “\(device ?? "")”. It is on: \(names).")
        }
        guard matches.count == 1 else {
            throw .badRequest("“\(bundle)” is on more than one device. Pass “device” with one of these ids: \(names).")
        }
        return match
    }

    private func row(_ rule: MockRule) -> MockRow {
        MockRow(rule, isConnected: client(of: rule)?.supportsMocks != nil, secrets: secrets)
    }
}

extension MockRule {

    nonisolated static func unsupportedMessage(_ app: String) -> String {
        "\(app) cannot use mocks. Update its Snag SDK to a version with mock support, and check that the app does not turn mocks off."
    }
}

/// A rule as query replies show it, without its body.
struct MockRow: Encodable, Equatable {
    let id: String
    let on: Bool
    /// False until the app connects to this run of Snag; the rule applies once it does.
    let appSeen: Bool
    let method: String
    let url: String
    let statusCode: Int
    let delayMs: Int
    let bodyBytes: Int
    let app: String?
    let bundleId: String
    let device: String?
    let deviceId: String

    init(_ rule: MockRule, isConnected: Bool, secrets: SecretRules) {
        id = rule.id
        on = rule.isOn
        appSeen = isConnected
        method = rule.method ?? "ANY"
        url = SecretMasking.maskURL(rule.url, rules: secrets)
        statusCode = rule.statusCode
        delayMs = rule.delayMs
        bodyBytes = rule.body.count
        app = rule.target.appName
        bundleId = rule.target.bundleId
        device = rule.target.deviceName
        deviceId = rule.target.deviceId
    }
}
