import Foundation
import Network
import CryptoKit
import CommonCrypto

/// Receives what the browser learns from the desktop app, on the browser's queue.
protocol SnagBrowserDelegate: AnyObject, Sendable {
    func browserDidConnect()
    /// The last connection to the desktop app closed.
    func browserDidDisconnect()
    func browserDidReceive(_ packet: SnagPacket)
}

/// Finds the desktop app over Bonjour and keeps authenticated connections to it.
/// Runs on `queue`, where Network delivers every callback.
actor SnagBrowser {

    nonisolated let queue: DispatchSerialQueue
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var settings: SnagSettings
    private let appInfo: SnagAppInfo
    private weak var delegate: (any SnagBrowserDelegate)?

    private var browser: NWBrowser?
    private var connections: [NWConnection] = []
    private let pendingPackets = SnagBoundedQueue<SnagPacket>(maxSize: SnagHeartbeat.maxPackets, maxBytes: 10_000_000) { $0.approximateBytes }
    /// Apart from the requests, so a chatty app cannot push those out.
    private let pendingLogs = SnagBoundedQueue<SnagPacket>(maxSize: 100, maxBytes: 1_000_000) { $0.approximateBytes }
    private var discoveredEndpoints: Set<NWEndpoint> = []
    private var connectingEndpoints: Set<NWEndpoint> = []
    private var lastPreAuthDropLogCount: Int = 0

    private var connectionKeys: [ObjectIdentifier: SymmetricKey] = [:]
    private var connectionAuthModes: [ObjectIdentifier: String] = [:] // "encrypted", "cleartext"

    private var heartbeats: [ObjectIdentifier: SnagHeartbeat] = [:]

    private let preAuthDropLogInterval = 100

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()

    init(settings: SnagSettings, appInfo: SnagAppInfo, queue: DispatchSerialQueue) {
        self.settings = settings
        self.appInfo = appInfo
        self.queue = queue
    }

    // MARK: - Entry points

    nonisolated func start(delegate: any SnagBrowserDelegate) {
        enqueue { browser in
            browser.delegate = delegate
            browser.startBrowsing()
        }
    }

    /// Later hello and outgoing packets carry this project and device.
    nonisolated func updateIdentity(project: SnagProject?, device: SnagDevice?) {
        enqueue { browser in
            browser.settings.project = project
            browser.settings.device = device
        }
    }

    nonisolated func send(packet: SnagPacket) {
        enqueue { $0.sendIsolated(packet: packet) }
    }

    nonisolated func queueMetricsSnapshot() -> SnagQueueMetricsSnapshot {
        let packets = pendingPackets.snapshot()
        let logs = pendingLogs.snapshot()
        return SnagQueueMetricsSnapshot(
            queuedPackets: packets.queuedPackets + logs.queuedPackets,
            droppedPackets: packets.droppedPackets + logs.droppedPackets,
            enqueuedPackets: packets.enqueuedPackets + logs.enqueuedPackets
        )
    }

    private nonisolated func enqueue(_ work: @escaping @Sendable (isolated SnagBrowser) -> Void) {
        queue.async { self.assumeIsolated(work) }
    }

    // MARK: - Browsing

    private func startBrowsing() {
        stopBrowsing()

        guard let type = settings.serviceType else {
            Snag.internalErrorLog("SnagBrowser: No Bonjour service type configured; not browsing.")
            return
        }
        let domain = (settings.serviceDomain?.isEmpty ?? true) ? "local" : (settings.serviceDomain ?? "local")

        let descriptor = NWBrowser.Descriptor.bonjour(type: type, domain: domain)
        let browser = NWBrowser(for: descriptor, using: .tcp)

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.assumeIsolated { $0.handleResultsChanged(results: results) }
        }

        browser.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                Snag.internalErrorLog("SnagBrowser: Browser failed with error: \(error)")
                self?.assumeIsolated { $0.restartBrowsing() }
            }
        }

        browser.start(queue: queue)
        self.browser = browser
    }

    /// Waits first, because a browser that cannot run fails again at once.
    private func restartBrowsing() {
        stopBrowsing()
        queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.assumeIsolated { if $0.browser == nil { $0.startBrowsing() } }
        }
    }

    private func handleResultsChanged(results: Set<NWBrowser.Result>) {
        Snag.internalDebugLog("SnagBrowser: Browser results changed. Found \(results.count) results.")
        discoveredEndpoints = Set(results.map { $0.endpoint }.filter { !isLegacyEndpoint($0) })
        for endpoint in discoveredEndpoints {
            let existingConnections = connections.filter { $0.endpoint == endpoint }
            let hasReadyConnection = existingConnections.contains { $0.state == .ready }

            if !hasReadyConnection && !connectingEndpoints.contains(endpoint) {
                let stale = existingConnections.filter { $0.state != .ready }
                stale.forEach {
                    $0.stateUpdateHandler = nil
                    $0.cancel()
                }
                connections.removeAll { candidate in stale.contains { $0 === candidate } }
                connect(with: endpoint)
            }
        }
    }

    // The desktop app publishes a companion cleartext service for old SDKs;
    // this SDK must never dial it: TLS against it hangs and leaks sockets.
    private func isLegacyEndpoint(_ endpoint: NWEndpoint) -> Bool {
        if case let .service(name, _, _, _) = endpoint {
            return name == "SnagLegacy" || name.hasSuffix("-legacy")
        }
        return false
    }

    private func connect(with endpoint: NWEndpoint) {
        connectingEndpoints.insert(endpoint)
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.enableKeepalive = true
        // The system's own default waits two hours before it checks a quiet connection.
        tcpOptions.keepaliveIdle = 10
        tcpOptions.keepaliveInterval = 5
        tcpOptions.keepaliveCount = 4
        tcpOptions.noDelay = true // Disable Nagle's algorithm for immediate sending

        let serverKey = trustKey(for: endpoint)

        let params: NWParameters
        if settings.isSecurityEnabled {
            let tlsOptions = NWProtocolTLS.Options()
            sec_protocol_options_set_verify_block(tlsOptions.securityProtocolOptions, { _, secTrust, completionHandler in
                switch SnagTrustStore.shared.verifyOrTrust(serverKey: serverKey, secTrust: secTrust) {
                case .trusted:
                    completionHandler(true)
                case let .mismatch(expected, actual):
                    SnagTrustStore.shared.updateTrust(serverKey: serverKey, fingerprint: actual)
                    Task { @MainActor in
                        Snag.reportIdentityMismatch(serverKey: serverKey, expected: expected, actual: actual)
                    }
                    completionHandler(true)
                case .invalid:
                    completionHandler(false)
                }
            }, queue)
            params = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        } else {
            params = NWParameters(tls: nil, tcp: tcpOptions)
        }

        let connection = NWConnection(to: endpoint, using: params)

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.assumeIsolated { browser in
                    browser.connectingEndpoints.remove(endpoint)
                    browser.handleConnected(connection)
                }
            case .failed, .cancelled:
                guard let self else {
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    return
                }
                self.assumeIsolated { $0.close(connection) }
            case .waiting(let error):
                // NWConnection recovers on its own; the connect timeout below covers a stuck one.
                Snag.internalDebugLog("SnagBrowser: Connection to \(endpoint) is waiting: \(error).")
            default:
                break
            }
        }

        connections.append(connection)
        connection.start(queue: queue)

        queue.asyncAfter(deadline: .now() + 15.0) { [weak self, weak connection] in
            guard let connection else { return }
            self?.assumeIsolated { browser in
                if connection.state != .ready, browser.connections.contains(where: { $0 === connection }) {
                    Snag.internalDebugLog("SnagBrowser: Connect timeout for \(endpoint). Cancelling.")
                    connection.cancel()
                }
            }
        }
    }

    private func handleConnected(_ connection: NWConnection) {
        sendHello(on: connection)
        delegate?.browserDidConnect() // Connected, but packets wait for auth_success.
        receive(on: connection)
    }

    private func sendHello(on connection: NWConnection) {
        let device = settings.device
        var helloPacket = SnagPacket()
        helloPacket.control = SnagControl(type: "hello", appInfo: appInfo, deviceId: device?.id)
        helloPacket.device = device
        helloPacket.project = settings.project

        // Sent in the clear: it precedes authentication.
        sendRaw(packet: helloPacket, on: connection)
    }

    private func sendRaw(packet: SnagPacket, on connection: NWConnection) {
        do {
            let packetData = try encoder.encode(packet)
            var headerLength = UInt64(packetData.count)

            if headerLength > 50_000_000 { return }

            let headerData = Data(bytes: &headerLength, count: MemoryLayout<UInt64>.size)
            var buffer = Data()
            buffer.reserveCapacity(headerData.count + packetData.count)
            buffer.append(headerData)
            buffer.append(packetData)
            sendData(buffer, on: connection)
        } catch {
            Snag.internalErrorLog("SnagBrowser: Encode error: \(error)")
        }
    }

    /// Closes a connection that ended or stopped answering, and connects again while the desktop app is announced.
    private func close(_ connection: NWConnection) {
        // stateUpdateHandler must be nilled: it strongly captures the connection, and
        // .failed connections never deliver .cancelled — the cycle leaks the socket.
        connection.stateUpdateHandler = nil
        connection.cancel()
        guard connections.contains(where: { $0 === connection }) else { return }
        connections.removeAll { $0 === connection }
        connectingEndpoints.remove(connection.endpoint)
        let unconfirmed = forget(connection)
        if authenticatedReadyConnections().isEmpty {
            unconfirmed.forEach(enqueuePendingPacket)
            delegate?.browserDidDisconnect()
        }
        scheduleReconnect(endpoint: connection.endpoint)
    }

    /// Drops what is known about a closed connection and returns the packets the desktop app has not confirmed.
    private func forget(_ connection: NWConnection) -> [SnagPacket] {
        let id = ObjectIdentifier(connection)
        SnagMockTable.shared.removeAll(from: id)
        SnagSimulator.shared.removeAll(from: id)
        connectionKeys[id] = nil
        connectionAuthModes[id] = nil
        return heartbeats.removeValue(forKey: id)?.unconfirmed ?? []
    }

    private func scheduleReconnect(endpoint: NWEndpoint) {
        queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.assumeIsolated { browser in
                guard browser.discoveredEndpoints.contains(endpoint) else { return }
                let isAlreadyConnected = browser.connections.contains { $0.endpoint == endpoint }
                let isConnecting = browser.connectingEndpoints.contains(endpoint)
                guard !isAlreadyConnected && !isConnecting else { return }
                browser.connect(with: endpoint)
            }
        }
    }

    private func stopBrowsing() {
        browser?.cancel()
        browser = nil

        // Every connection misses the same newest packets, so the longest list holds them all.
        var unconfirmed: [SnagPacket] = []
        for connection in connections {
            connection.stateUpdateHandler = nil
            connection.cancel()
            let own = forget(connection)
            if own.count > unconfirmed.count { unconfirmed = own }
        }
        unconfirmed.forEach(enqueuePendingPacket)
        if !connections.isEmpty { delegate?.browserDidDisconnect() }
        connections.removeAll()
        discoveredEndpoints.removeAll()
        connectingEndpoints.removeAll()
    }

    // MARK: - Pre-auth queue

    private func enqueuePendingPacket(_ packet: SnagPacket) {
        let queue = packet.log == nil ? pendingPackets : pendingLogs
        guard queue.enqueue(packet) else { return }
        let droppedPackets = queueMetricsSnapshot().droppedPackets
        let shouldLogDrop = droppedPackets == 1 || (droppedPackets - lastPreAuthDropLogCount) >= preAuthDropLogInterval

        if shouldLogDrop {
            lastPreAuthDropLogCount = droppedPackets
            Snag.internalDebugLog("SnagBrowser: Pre-auth queue full. Dropping oldest packet. dropped=\(droppedPackets)")
        }
    }

    private func authenticatedReadyConnections() -> [(NWConnection, String)] {
        var result: [(NWConnection, String)] = []
        result.reserveCapacity(connections.count)
        for connection in connections {
            guard connection.state == .ready,
                  let mode = connectionAuthModes[ObjectIdentifier(connection)] else { continue }
            result.append((connection, mode))
        }
        return result
    }

    private func flushPendingPackets() {
        guard queueMetricsSnapshot().queuedPackets > 0 else { return }

        let authenticatedConnections = authenticatedReadyConnections()
        guard !authenticatedConnections.isEmpty else { return }

        for packet in pendingPackets.drain() + pendingLogs.drain() {
            for (connection, mode) in authenticatedConnections {
                sendPreparedPacket(packet, on: connection, mode: mode)
            }
        }
    }

    // MARK: - Receiving

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 8, maximumLength: 8) { [weak self] data, _, isComplete, error in
            self?.assumeIsolated { browser in
                browser.handleHeader(data: data, isComplete: isComplete, error: error, on: connection)
            }
        }
    }

    private func handleHeader(data: Data?, isComplete: Bool, error: NWError?, on connection: NWConnection) {
        if let error {
            Snag.internalErrorLog("SnagBrowser: Receive header error: \(error)")
            close(connection)
            return
        }

        guard let data, data.count == 8 else {
            close(connection)
            return
        }

        guard let length = lengthOf(data: data) else {
            Snag.internalErrorLog("SnagBrowser: Invalid length header")
            close(connection)
            return
        }

        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] data, _, isComplete, error in
            self?.assumeIsolated { browser in
                browser.handleBody(data: data, isComplete: isComplete, error: error, on: connection)
            }
        }
    }

    private func handleBody(data: Data?, isComplete: Bool, error: NWError?, on connection: NWConnection) {
        if let error {
            Snag.internalErrorLog("SnagBrowser: Receive body error: \(error)")
            close(connection)
            return
        }

        if let data {
            parseBody(data: data, from: connection)
        }

        if isComplete {
            close(connection)
        } else {
            receive(on: connection)
        }
    }

    private func lengthOf(data: Data) -> Int? {
        if data.count < MemoryLayout<UInt64>.stride { return nil }
        let length = data.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
        if length == 0 || length > 50_000_000 { return nil }
        return Int(length)
    }

    private func parseBody(data: Data, from connection: NWConnection) {
        do {
            let packet = try decoder.decode(SnagPacket.self, from: data)

            if packet.control?.type == "auth_success" {
                handleAuthSuccess(packet: packet, connection: connection)
                return
            }

            if packet.control?.type == "pong" {
                heartbeats[ObjectIdentifier(connection)]?.answered()
                return
            }

            if packet.control?.type == "mockRules" {
                handleMockRules(packet.control?.mockRules, from: connection)
                return
            }

            if packet.control?.type == "simulation" {
                handleSimulation(packet.control?.simulation, from: connection)
                return
            }

            delegate?.browserDidReceive(packet)
        } catch {
            Snag.internalErrorLog("SnagBrowser: Parse error: \(error)")
        }
    }

    private func trustKey(for endpoint: NWEndpoint) -> String {
        switch endpoint {
        case let .service(name, type, domain, _):
            return "\(name.lowercased())|\(type.lowercased())|\(domain.lowercased())"
        case let .hostPort(host, port):
            return "\(host.debugDescription.lowercased()):\(port.rawValue)"
        default:
            return endpoint.debugDescription.lowercased()
        }
    }

    // MARK: - Handshake

    private func handleAuthSuccess(packet: SnagPacket, connection: NWConnection) {
        guard let mode = packet.control?.authMode else { return }

        let id = ObjectIdentifier(connection)
        connectionAuthModes[id] = mode
        Snag.internalDebugLog("SnagBrowser: Auth Success! Mode: \(mode)")

        if packet.control?.answersPings == true, heartbeats[id] == nil {
            heartbeats[id] = SnagHeartbeat()
            scheduleHeartbeat(on: connection)
        }
        flushPendingPackets()
    }

    // MARK: - Heartbeat

    private func scheduleHeartbeat(on connection: NWConnection) {
        queue.asyncAfter(deadline: .now() + SnagHeartbeat.interval) { [weak self, weak connection] in
            guard let connection else { return }
            self?.assumeIsolated { $0.beat(on: connection) }
        }
    }

    private func beat(on connection: NWConnection) {
        guard connections.contains(where: { $0 === connection }),
              let step = heartbeats[ObjectIdentifier(connection)]?.tick() else { return }
        switch step {
        case .ping:
            sendRaw(packet: SnagPacket(control: SnagControl(type: "ping")), on: connection)
        case .wait:
            break
        case .lost:
            Snag.internalDebugLog("SnagBrowser: \(connection.endpoint) stopped answering. Reconnecting.")
            close(connection)
            return
        }
        scheduleHeartbeat(on: connection)
    }

    // MARK: - Mocks

    /// The rules last until this connection closes, so an app never stays mocked after the desktop app is gone.
    private func handleMockRules(_ rules: [SnagMockRule]?, from connection: NWConnection) {
        guard settings.allowsMocks, let rules, connectionAuthModes[ObjectIdentifier(connection)] != nil,
              connections.contains(where: { $0 === connection }) else { return }
        SnagMockTable.shared.set(rules, from: ObjectIdentifier(connection))
    }

    /// The conditions last until this connection closes, like the rules.
    private func handleSimulation(_ simulation: SnagSimulation?, from connection: NWConnection) {
        guard settings.allowsMocks, let simulation, connectionAuthModes[ObjectIdentifier(connection)] != nil,
              connections.contains(where: { $0 === connection }) else { return }
        SnagSimulator.shared.set(simulation, from: ObjectIdentifier(connection))
    }

    // MARK: - Sending

    private func sendData(_ data: Data, on connection: NWConnection) {
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let error else { return }
            Snag.internalErrorLog("SnagBrowser: Send error: \(error)")
            self?.assumeIsolated { $0.close(connection) }
        })
    }

    private func sendIsolated(packet: SnagPacket) {
        var finalPacket = packet
        if finalPacket.project == nil {
            finalPacket.project = settings.project
        }
        if finalPacket.device == nil {
            finalPacket.device = settings.device
        }

        let authenticatedConnections = authenticatedReadyConnections()

        if authenticatedConnections.isEmpty {
            enqueuePendingPacket(finalPacket)
            return
        }

        for (connection, mode) in authenticatedConnections {
            sendPreparedPacket(finalPacket, on: connection, mode: mode)
        }
    }

    private func sendPreparedPacket(_ packet: SnagPacket, on connection: NWConnection, mode: String) {
        heartbeats[ObjectIdentifier(connection)]?.sent(packet)
        if mode == "encrypted" {
            guard let key = connectionKeys[ObjectIdentifier(connection)] else {
                Snag.internalErrorLog("SnagBrowser: Missing key for encrypted connection.")
                return
            }
            do {
                let plaintext = try encoder.encode(packet)
                let (ciphertext, nonce) = try SnagCrypto.encrypt(data: plaintext, key: key)

                var wrapperPacket = SnagPacket()
                wrapperPacket.control = SnagControl(type: "data", encryptedPayload: ciphertext, encryptedNonce: nonce)
                wrapperPacket.device = packet.device
                wrapperPacket.project = packet.project

                sendRaw(packet: wrapperPacket, on: connection)
            } catch {
                Snag.internalErrorLog("SnagBrowser: Encryption Error: \(error)")
            }
        } else {
            sendRaw(packet: packet, on: connection)
        }
    }
}
