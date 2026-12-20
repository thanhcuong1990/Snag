import Cocoa
import Network

protocol SnagLegacyPublisherDelegate: AnyObject {
    func legacyPublisher(_ publisher: SnagLegacyPublisher, didPromoteConnection connection: NWConnection, deviceId: String?, packet: SnagPacket)
    func legacyPublisher(_ publisher: SnagLegacyPublisher, didFailWithError error: Error)
}

/// All mutable state is confined to the `queue` it is created with, which the
/// owning `SnagPublisher` also uses; every Network callback is started on it.
final class SnagLegacyPublisher: NSObject, @unchecked Sendable {

    weak var delegate: SnagLegacyPublisherDelegate?

    private var listener: NWListener?
    private let queue: DispatchQueue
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

    init(queue: DispatchQueue) {
        self.queue = queue
    }
    
    func start() {
        guard let port = self.legacyCompatibilityPort() else {
            Log.legacyPublisher.error("Failed to start listener: invalid port")
            return
        }
        
        let serviceName = self.legacyCompatibilityServiceName()
        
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
                self?.handleListenerStateUpdate(state, port: port)
            }
            
            listener.newConnectionHandler = { [weak self] connection in
                self?.handleNewConnection(connection)
            }
            
            listener.start(queue: self.queue)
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
    
    var port: NWEndpoint.Port? {
        return listener?.port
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
            guard let self else { return }
            switch state {
            case .cancelled:
                queue.async {
                    self.removePendingConnection(connection)
                    connection.stateUpdateHandler = nil
                }
            case .failed:
                queue.async { self.closePendingConnection(connection) }
            default:
                break
            }
        }
        connection.start(queue: self.queue)
        self.receiveData(on: connection)

        queue.asyncAfter(deadline: .now() + Self.promotionTimeout) { [weak self, weak connection] in
            guard let self, let connection else { return }
            if self.pendingConnections.contains(where: { $0 === connection }) {
                Log.legacyPublisher.notice("Promotion timeout, closing \(String(describing: connection.endpoint))")
                self.closePendingConnection(connection)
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
         connection.receive(minimumIncompleteLength: 8, maximumLength: 8) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            
            if error != nil {
                self.closePendingConnection(connection)
                return
            }

            guard let data, data.count == 8, let length = self.lengthOf(data: data) else {
                self.closePendingConnection(connection)
                return
            }

            connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] bodyData, _, bodyIsComplete, bodyError in
                guard let self else { return }

                if bodyError != nil {
                    self.closePendingConnection(connection)
                    return
                }

                if let bodyData {
                    self.processReceivedData(bodyData, from: connection)
                }

                // We don't continue receiving loop here because we either promote or drop for legacy
                if !bodyIsComplete {
                     // For legacy promotion, we might hand off the connection, so we stop reading here?
                     // Actually, the original code promotes and then forwards packet.
                     // But if it's promoted, `SnagPublisher` takes over.
                } else if self.pendingConnections.contains(where: { $0 === connection }) {
                    self.closePendingConnection(connection)
                }
            }
        }
    }
    
    private func processReceivedData(_ data: Data, from connection: NWConnection) {
        do {
            let snagPacket = try self.jsonDecoder.decode(SnagPacket.self, from: data)
            let deviceId = (snagPacket.device?.deviceId ?? snagPacket.control?.deviceId)?.lowercased()
             
            if shouldAcceptLegacyPacket(snagPacket) {
                Log.legacyPublisher.info("Promoting legacy connection from \(String(describing: connection.endpoint))")
                removePendingConnection(connection)
                delegate?.legacyPublisher(self, didPromoteConnection: connection, deviceId: deviceId, packet: snagPacket)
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
    
    private func lengthOf(data: Data) -> Int? {
        guard data.count >= 8 else { return nil }
        let length = data.withUnsafeBytes { $0.load(as: UInt64.self) }
        return (length > 0 && length <= 50_000_000) ? Int(length) : nil
    }
}
