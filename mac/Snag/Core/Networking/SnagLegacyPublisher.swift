import Foundation
import Network

protocol SnagLegacyPublisherDelegate: AnyObject, Sendable {
    /// Called on the shared queue with the connection and the packet JSON that promoted it.
    func legacyPublisher(_ publisher: SnagLegacyPublisher, didPromote connection: NWConnection, deviceId: String?, json: Data)
    func legacyPublisher(_ publisher: SnagLegacyPublisher, didFailWithError error: Error)
}

/// Accepts cleartext connections from older SDKs and hands valid ones to its delegate.
/// Runs on the queue it shares with `SnagPublisher`.
actor SnagLegacyPublisher {

    private nonisolated let queue: DispatchSerialQueue
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private weak var delegate: (any SnagLegacyPublisherDelegate)?

    private var listener: NWListener?
    // Connections accepted but not yet promoted. Cancelled en-masse on stop()
    // so they don't linger after the publisher is torn down.
    private var pendingConnections: [NWConnection] = []

    // TLS clients also discover and dial this cleartext port; unpromoted
    // connections must be cancelled or fds accumulate until EMFILE aborts the app.
    private static let maxPendingConnections = 32
    private static let promotionTimeout: TimeInterval = 15

    private let jsonDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()

    init(queue: DispatchSerialQueue, delegate: any SnagLegacyPublisherDelegate) {
        self.queue = queue
        self.delegate = delegate
    }

    func start() {
        guard let port = legacyCompatibilityPort() else {
            Log.legacyPublisher.error("Failed to start listener: invalid port")
            return
        }

        let serviceName = legacyCompatibilityServiceName()

        do {
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.enableKeepalive = true
            tcpOptions.noDelay = true

            let params = NWParameters(tls: nil, tcp: tcpOptions)
            params.includePeerToPeer = true

            let listener = try NWListener(using: params, on: port)

            listener.service = NWListener.Service(
                name: serviceName.isEmpty ? nil : serviceName,
                type: SnagConfiguration.netServiceType,
                domain: SnagConfiguration.netServiceDomain.isEmpty ? nil : SnagConfiguration.netServiceDomain
            )

            listener.stateUpdateHandler = { [weak self] state in
                self?.assumeIsolated { $0.handleListenerStateUpdate(state, port: port) }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.assumeIsolated { $0.handleNewConnection(connection) }
            }

            listener.start(queue: queue)
            self.listener = listener

            Log.legacyPublisher.info("Started listening on port \(port.rawValue)")
        } catch {
            Log.legacyPublisher.error("Failed to start listener on \(String(describing: port), privacy: .public): \(String(describing: error), privacy: .public)")
            delegate?.legacyPublisher(self, didFailWithError: error)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        pendingConnections.forEach {
            $0.stateUpdateHandler = nil
            $0.cancel()
        }
        pendingConnections.removeAll()
    }

    private func handleListenerStateUpdate(_ state: NWListener.State, port: NWEndpoint.Port) {
        switch state {
        case .ready:
            Log.legacyPublisher.info("Listener ready on \(String(describing: port), privacy: .public)")
        case .failed(let error):
            Log.legacyPublisher.error("Listener failed on \(String(describing: port), privacy: .public): \(String(describing: error), privacy: .public)")
            delegate?.legacyPublisher(self, didFailWithError: error)
            stop()
        default:
            break
        }
    }

    private func handleNewConnection(_ connection: NWConnection) {
        guard pendingConnections.count < Self.maxPendingConnections else {
            Log.legacyPublisher.notice("Pending connection cap reached, refusing \(String(describing: connection.endpoint))")
            connection.cancel()
            return
        }

        pendingConnections.append(connection)
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled:
                self?.assumeIsolated { publisher in
                    publisher.removePendingConnection(connection)
                    connection.stateUpdateHandler = nil
                }
            case .failed:
                self?.assumeIsolated { $0.closePendingConnection(connection) }
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveData(on: connection)

        queue.asyncAfter(deadline: .now() + Self.promotionTimeout) { [weak self, weak connection] in
            guard let connection else { return }
            self?.assumeIsolated { publisher in
                if publisher.pendingConnections.contains(where: { $0 === connection }) {
                    Log.legacyPublisher.notice("Promotion timeout, closing \(String(describing: connection.endpoint))")
                    publisher.closePendingConnection(connection)
                }
            }
        }
    }

    private func removePendingConnection(_ connection: NWConnection) {
        pendingConnections.removeAll { $0 === connection }
    }

    // stateUpdateHandler must be nilled: it strongly captures the connection, and
    // .failed connections never deliver .cancelled — the cycle leaks the fd (EMFILE).
    private func closePendingConnection(_ connection: NWConnection) {
        removePendingConnection(connection)
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func receiveData(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 8, maximumLength: 8) { [weak self] data, _, _, error in
            self?.assumeIsolated { $0.handleHeader(data: data, error: error, on: connection) }
        }
    }

    private func handleHeader(data: Data?, error: NWError?, on connection: NWConnection) {
        guard error == nil, let data, let length = SnagFrame.length(ofHeader: data) else {
            closePendingConnection(connection)
            return
        }

        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] bodyData, _, bodyIsComplete, bodyError in
            self?.assumeIsolated { publisher in
                publisher.handleBody(bodyData, isComplete: bodyIsComplete, error: bodyError, on: connection)
            }
        }
    }

    private func handleBody(_ bodyData: Data?, isComplete: Bool, error: NWError?, on connection: NWConnection) {
        if error != nil {
            closePendingConnection(connection)
            return
        }

        if let bodyData {
            processReceivedData(bodyData, from: connection)
        }

        // Reading stops here: a promoted connection is read by SnagPublisher from now on.
        if isComplete, pendingConnections.contains(where: { $0 === connection }) {
            closePendingConnection(connection)
        }
    }

    private func processReceivedData(_ data: Data, from connection: NWConnection) {
        do {
            let snagPacket = try jsonDecoder.decode(SnagPacket.self, from: data)
            let deviceId = (snagPacket.device?.deviceId ?? snagPacket.control?.deviceId)?.lowercased()

            if shouldAcceptLegacyPacket(snagPacket) {
                Log.legacyPublisher.info("Promoting legacy connection from \(String(describing: connection.endpoint))")
                removePendingConnection(connection)
                delegate?.legacyPublisher(self, didPromote: connection, deviceId: deviceId, json: data)
            } else {
                Log.legacyPublisher.notice("Ignored non-legacy packet from \(String(describing: connection.endpoint))")
                closePendingConnection(connection)
            }
        } catch {
            Log.legacyPublisher.error("Parse error: \(String(describing: error), privacy: .public)")
            closePendingConnection(connection)
        }
    }

    // MARK: - Legacy Logic

    private func shouldAcceptLegacyPacket(_ packet: SnagPacket) -> Bool {
        if packet.requestInfo != nil || packet.log != nil {
            return true
        }

        // Older Android clients may send an initial metadata-only packet
        // (device/project without control/request/log) before any request data.
        if packet.device != nil || packet.project != nil {
            return true
        }

        guard let controlType = packet.control?.type else { return false }
        let legacyControlTypes: Set<String> = [
            "appInfoResponse",
            "logStreamingControl",
            "logStreamingStatusRequest",
            "logStreamingStatusResponse",
            "appInfoRequest",
            "ping"
        ]
        return legacyControlTypes.contains(controlType)
    }

    private func legacyCompatibilityPort() -> NWEndpoint.Port? {
        let candidate = Int(SnagConfiguration.netServicePort) + 1
        guard candidate > 0 && candidate <= Int(UInt16.max) else { return nil }
        return NWEndpoint.Port(rawValue: UInt16(candidate))
    }

    private func legacyCompatibilityServiceName() -> String {
        if SnagConfiguration.netServiceName.isEmpty {
            return "SnagLegacy"
        }
        return "\(SnagConfiguration.netServiceName)-legacy"
    }
}
