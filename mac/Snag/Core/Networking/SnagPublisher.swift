import Foundation
import Network

@MainActor
protocol SnagPublisherDelegate: AnyObject, Sendable {
    func didGetPacket(publisher: SnagPublisher, packet: SnagPacket)
    func didChangeConnections(publisher: SnagPublisher, clientKeys: Set<String>)
}

/// Wire format: an 8-byte little-endian length, then the JSON packet.
enum SnagFrame {
    static let headerSize = 8

    static func make(for packet: SnagPacket) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(packet)
        var length = UInt64(data.count)
        var buffer = Data(bytes: &length, count: headerSize)
        buffer.append(data)
        return buffer
    }

    /// The body length a header announces, or nil when the header is invalid.
    static func length(ofHeader data: Data) -> Int? {
        guard data.count == headerSize else { return nil }
        let length = data.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
        return (length > 0 && length <= 50_000_000) ? Int(length) : nil
    }
}

extension NWProtocolTCP.Options {
    /// Notices within half a minute that a client lost its network or power. The system's default waits two hours.
    static func forClients() -> NWProtocolTCP.Options {
        let options = NWProtocolTCP.Options()
        options.enableKeepalive = true
        options.keepaliveIdle = 10
        options.keepaliveInterval = 5
        options.keepaliveCount = 4
        options.noDelay = true
        return options
    }
}

/// Listens for SDK connections and delivers their packets to the main actor.
/// Runs on `queue`, where Network delivers every callback.
actor SnagPublisher {

    private nonisolated let queue = DispatchSerialQueue(label: "com.snag.publisher.queue")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private weak var delegate: (any SnagPublisherDelegate)?

    private enum ListenerPurpose {
        case primarySecure
        case primaryCleartext
    }

    /// A packet's JSON waiting for the next batch to the main actor.
    private struct PendingFrame: Sendable {
        let json: Data
        /// Filled into a packet that arrived without a device id.
        let deviceId: String?
        /// Filled into a packet that arrived without a bundle id.
        let bundleId: String?
    }

    private var primaryListener: NWListener?
    private var legacyPublisher: SnagLegacyPublisher?
    private var connections: [NWConnection] = []
    private var authenticatedConnections: Set<ObjectIdentifier> = []
    private var deviceConnections: [String: NWConnection] = [:] {
        didSet { reportConnectionsIfChanged() }
    }
    private var reportedClientKeys: Set<String> = []
    private var connectionBundleIds: [ObjectIdentifier: String] = [:]

    // Connections that never produce a decodable frame must be reaped or fds
    // accumulate until EMFILE aborts the app.
    private var validatedConnections: Set<ObjectIdentifier> = []
    private static let maxConnections = 128
    private static let firstFrameTimeout: TimeInterval = 30

    private let identityManager = SnagIdentityManager()

    private let jsonDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        decoder.userInfo[.skipsRequestInfo] = true
        return decoder
    }()

    private var pendingMainFrames: [PendingFrame] = []
    private var mainFlushScheduled = false
    private static let mainCoalesceInterval: DispatchTimeInterval = .milliseconds(16)

    // After sleep/wake or a Wi-Fi flap, NWListener and its Bonjour registration
    // become useless even though the listener may still report .ready, and clients
    // can't rediscover the service. The path monitor rebuilds the listener on every
    // transition into .satisfied so discovery re-advertises.
    private let pathMonitor = NWPathMonitor()
    private var pathMonitorStarted = false
    private var lastPathSatisfied = false
    private var publishRequested = false
    private var publishRetryScheduled = false

    // MARK: - Entry points

    nonisolated func startPublishing(delegate: any SnagPublisherDelegate) {
        enqueue { publisher in
            publisher.delegate = delegate
            publisher.publishRequested = true
            publisher.ensurePathMonitorStarted()
            publisher.relisten()
        }
    }

    /// Rebuilds the listener after the system wakes from sleep.
    nonisolated func handleSystemWake() {
        enqueue { publisher in
            // Connections and the Bonjour registration are dead after sleep even when
            // NWListener.state reads .ready. NWPathMonitor often lags 1–2s behind real
            // availability after wake, so a delayed relist backs up the path handler.
            publisher.stopListening()
            publisher.lastPathSatisfied = false

            publisher.queue.asyncAfter(deadline: .now() + 2.0) { [weak publisher] in
                publisher?.assumeIsolated { publisher in
                    publisher.lastPathSatisfied = publisher.pathMonitor.currentPath.status == .satisfied
                    publisher.relisten()
                }
            }
        }
    }

    nonisolated func stopPublishing() {
        enqueue { publisher in
            publisher.publishRequested = false
            publisher.stopListening()
        }
    }

    /// Encodes on the caller's thread; only the bytes cross onto `queue`.
    nonisolated func send(packet: SnagPacket, toClientKey clientKey: String) {
        let frame: Data
        do {
            frame = try SnagFrame.make(for: packet)
        } catch {
            Log.publisher.error("Encode error: \(String(describing: error), privacy: .public)")
            return
        }
        enqueue { publisher in
            guard let connection = publisher.deviceConnections[clientKey] else { return }
            publisher.send(frame: frame, toConnection: connection)
        }
    }

    private nonisolated func enqueue(_ work: @escaping @Sendable (isolated SnagPublisher) -> Void) {
        queue.async { self.assumeIsolated(work) }
    }

    // MARK: - Listening

    private func ensurePathMonitorStarted() {
        guard !pathMonitorStarted else { return }
        pathMonitorStarted = true
        lastPathSatisfied = pathMonitor.currentPath.status == .satisfied
        pathMonitor.pathUpdateHandler = { [weak self] path in
            self?.assumeIsolated { $0.handlePathUpdate(path) }
        }
        pathMonitor.start(queue: queue)
    }

    private func handlePathUpdate(_ path: NWPath) {
        let satisfied = path.status == .satisfied
        let wasSatisfied = lastPathSatisfied
        lastPathSatisfied = satisfied

        // Wake/reconnect: tear down any stale listener and rebuild so Bonjour re-announces on the
        // now-current interface. Without a network the listener stays, for simulators and emulators
        // on this Mac.
        if satisfied && !wasSatisfied { relisten() }
    }

    private func relisten() {
        guard publishRequested else { return }

        stopListening()

        guard let primaryPort = NWEndpoint.Port(rawValue: UInt16(SnagConfiguration.netServicePort)) else {
            Log.publisher.error("Invalid primary port \(SnagConfiguration.netServicePort)")
            schedulePublishRetry()
            return
        }

        if SnagConfiguration.isSecurityEnabled {
            primaryListener = startListener(purpose: .primarySecure, port: primaryPort, useTLS: true)

            let legacyPublisher = SnagLegacyPublisher(queue: queue, delegate: self)
            legacyPublisher.assumeIsolated { $0.start() }
            self.legacyPublisher = legacyPublisher
        } else {
            primaryListener = startListener(purpose: .primaryCleartext, port: primaryPort, useTLS: false)
        }
    }

    private func startListener(purpose: ListenerPurpose, port: NWEndpoint.Port, useTLS: Bool) -> NWListener? {
        do {
            let tcpOptions = NWProtocolTCP.Options.forClients()

            let params: NWParameters
            if useTLS {
                let tlsOptions = NWProtocolTLS.Options()
                sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)
                sec_protocol_options_set_max_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv13)

                if let identity = identityManager.getIdentity() {
                    sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, identity)
                } else {
                    Log.publisher.error("Failed to get TLS identity")
                }
                params = NWParameters(tls: tlsOptions, tcp: tcpOptions)
            } else {
                params = NWParameters(tls: nil, tcp: tcpOptions)
            }

            params.includePeerToPeer = true

            let listener = try NWListener(using: params, on: port)

            let serviceName = SnagConfiguration.netServiceName
            listener.service = NWListener.Service(
                name: serviceName.isEmpty ? nil : serviceName,
                type: SnagConfiguration.netServiceType,
                domain: SnagConfiguration.netServiceDomain.isEmpty ? nil : SnagConfiguration.netServiceDomain
            )

            listener.stateUpdateHandler = { [weak self] state in
                self?.assumeIsolated { $0.handleListenerStateUpdate(state, purpose: purpose, port: port) }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.assumeIsolated { $0.setupConnection(connection) }
            }

            listener.start(queue: queue)
            return listener
        } catch {
            Log.publisher.error("Failed to start \(String(describing: purpose), privacy: .public) listener on \(String(describing: port), privacy: .public): \(String(describing: error), privacy: .public)")
            schedulePublishRetry()
            return nil
        }
    }

    private func handleListenerStateUpdate(_ state: NWListener.State, purpose: ListenerPurpose, port: NWEndpoint.Port) {
        guard case .failed(let error) = state else { return }
        Log.publisher.error("\(String(describing: purpose), privacy: .public) listener failed on \(String(describing: port), privacy: .public): \(String(describing: error), privacy: .public)")
        primaryListener?.cancel()
        primaryListener = nil
        schedulePublishRetry()
    }

    private func schedulePublishRetry() {
        if publishRetryScheduled { return }
        publishRetryScheduled = true
        queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.assumeIsolated { publisher in
                publisher.publishRetryScheduled = false
                publisher.publishRequested = true
                publisher.ensurePathMonitorStarted()
                publisher.relisten()
            }
        }
    }

    private func stopListening() {
        primaryListener?.cancel()
        primaryListener = nil
        legacyPublisher?.assumeIsolated { $0.stop() }
        legacyPublisher = nil

        connections.forEach {
            $0.stateUpdateHandler = nil
            $0.cancel()
        }
        connections.removeAll()
        deviceConnections.removeAll()
        authenticatedConnections.removeAll()
        validatedConnections.removeAll()
        flushMainFrames()
    }

    // MARK: - Connections

    private func setupConnection(_ connection: NWConnection) {
        guard connections.count < Self.maxConnections else {
            Log.publisher.notice("Connection cap reached, refusing \(String(describing: connection.endpoint))")
            connection.cancel()
            return
        }

        connection.stateUpdateHandler = { [weak self] state in
            self?.assumeIsolated { publisher in
                switch state {
                case .ready:
                    publisher.receiveData(on: connection)
                case .failed(let error):
                    Log.publisher.error("Connection failed: \(String(describing: error), privacy: .public)")
                    publisher.evictConnection(connection, reason: "state_failed")
                case .cancelled:
                    publisher.removeConnection(connection)
                    connection.stateUpdateHandler = nil
                default:
                    break
                }
            }
        }

        connections.append(connection)
        connection.start(queue: queue)
        scheduleFirstFrameTimeout(for: connection)
    }

    private func scheduleFirstFrameTimeout(for connection: NWConnection) {
        queue.asyncAfter(deadline: .now() + Self.firstFrameTimeout) { [weak self, weak connection] in
            guard let connection else { return }
            self?.assumeIsolated { publisher in
                let isTracked = publisher.connections.contains { $0 === connection }
                if isTracked && !publisher.validatedConnections.contains(ObjectIdentifier(connection)) {
                    publisher.evictConnection(connection, reason: "first_frame_timeout")
                }
            }
        }
    }

    private func removeConnection(_ connection: NWConnection) {
        connections.removeAll { $0 === connection }
        deviceConnections = deviceConnections.filter { $0.value !== connection }
        authenticatedConnections.remove(ObjectIdentifier(connection))
        validatedConnections.remove(ObjectIdentifier(connection))
        connectionBundleIds.removeValue(forKey: ObjectIdentifier(connection))
    }

    private func reportConnectionsIfChanged() {
        let clientKeys = Set(deviceConnections.keys)
        guard clientKeys != reportedClientKeys, let delegate else { return }
        reportedClientKeys = clientKeys
        Task { @MainActor in
            delegate.didChangeConnections(publisher: self, clientKeys: clientKeys)
        }
    }

    // stateUpdateHandler must be nilled: it strongly captures the connection, and
    // .failed connections never deliver .cancelled — the cycle leaks the fd (EMFILE).
    private func evictConnection(_ connection: NWConnection, reason: String) {
        Log.publisher.notice("Evicting connection (\(String(describing: connection.endpoint))) reason=\(reason, privacy: .public)")
        removeConnection(connection)
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    // MARK: - Receiving

    private func receiveData(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 8, maximumLength: 8) { [weak self] data, _, _, error in
            self?.assumeIsolated { $0.handleHeader(data: data, error: error, on: connection) }
        }
    }

    private func handleHeader(data: Data?, error: NWError?, on connection: NWConnection) {
        if error != nil {
            evictConnection(connection, reason: "receive_error")
            return
        }

        guard let data, let length = SnagFrame.length(ofHeader: data) else {
            evictConnection(connection, reason: "invalid_header")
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
            evictConnection(connection, reason: "body_receive_error")
            return
        }

        if let bodyData {
            processReceivedData(bodyData, from: connection)
        }

        if isComplete {
            evictConnection(connection, reason: "stream_complete")
        } else {
            receiveData(on: connection)
        }
    }

    private func processReceivedData(_ data: Data, from connection: NWConnection) {
        let packet: SnagPacket
        do {
            packet = try jsonDecoder.decode(SnagPacket.self, from: data)
        } catch {
            Log.publisher.error("parse error: \(String(describing: error), privacy: .public)")
            return
        }

        validatedConnections.insert(ObjectIdentifier(connection))
        let type = packet.control?.type
        let deviceId = (packet.device?.deviceId ?? packet.control?.deviceId)?.lowercased()
        let bundleId = packet.project?.bundleId ?? connectionBundleIds[ObjectIdentifier(connection)]

        if type == "hello" {
            handleHello(packet: packet, json: data, connection: connection)
            return
        }

        if type == "ping" {
            answerPing(on: connection)
            return
        }

        if isTrusted(connection: connection, packetType: type ?? "data") {
            forwardToMain(json: data, from: connection, deviceId: deviceId, bundleId: bundleId)
        }
    }

    private func isTrusted(connection: NWConnection, packetType: String) -> Bool {
        let isTrusted = authenticatedConnections.contains(ObjectIdentifier(connection))
        if SnagConfiguration.isSecurityEnabled && !isTrusted {
            Log.publisher.notice("Dropped unauthorized [\(packetType, privacy: .public)] packet from \(String(describing: connection.endpoint))")
            return false
        }
        return true
    }

    private func handleHello(packet: SnagPacket, json: Data, connection: NWConnection) {
        guard let deviceId = (packet.device?.deviceId ?? packet.control?.deviceId)?.lowercased(),
              let clientKey = packet.clientKey else { return }

        if let existing = deviceConnections[clientKey], existing !== connection {
            Log.publisher.notice("Closing stale connection for \(clientKey)")
            removeConnection(existing)
            existing.cancel()
        }

        deviceConnections[clientKey] = connection
        authenticatedConnections.insert(ObjectIdentifier(connection))
        if let bundleId = packet.project?.bundleId {
            connectionBundleIds[ObjectIdentifier(connection)] = bundleId
        }

        guard let successFrame = sendAuthSuccess(echoing: packet, deviceId: deviceId, to: connection) else { return }
        enqueueForMain(PendingFrame(json: json, deviceId: nil, bundleId: nil))
        enqueueForMain(PendingFrame(json: Data(successFrame.dropFirst(SnagFrame.headerSize)), deviceId: nil, bundleId: nil))
    }

    private func answerPing(on connection: NWConnection) {
        guard authenticatedConnections.contains(ObjectIdentifier(connection)) else { return }
        let pong = SnagPacket()
        pong.control = SnagControl(type: "pong")
        do {
            send(frame: try SnagFrame.make(for: pong), toConnection: connection)
        } catch {
            Log.publisher.error("Encode error: \(String(describing: error), privacy: .public)")
        }
    }

    /// Sends `auth_success` and returns the frame sent.
    private func sendAuthSuccess(echoing packet: SnagPacket, deviceId: String, to connection: NWConnection) -> Data? {
        let successPacket = SnagPacket()
        successPacket.control = SnagControl(type: "auth_success", deviceId: deviceId, authMode: "cleartext", answersPings: true)
        successPacket.device = packet.device
        successPacket.project = packet.project
        do {
            let frame = try SnagFrame.make(for: successPacket)
            send(frame: frame, toConnection: connection)
            return frame
        } catch {
            Log.publisher.error("Encode error: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    // MARK: - Delivery to the main actor

    private func forwardToMain(json: Data, from connection: NWConnection, deviceId: String?, bundleId: String?) {
        if let clientKey = SnagClientKey.make(deviceId: deviceId, bundleId: bundleId),
           deviceConnections[clientKey] !== connection {
            deviceConnections[clientKey] = connection
        }
        enqueueForMain(PendingFrame(json: json, deviceId: deviceId, bundleId: bundleId))
    }

    // Coalesce per-packet main-thread hops into batches to reduce dispatch overhead under bursts.
    private func enqueueForMain(_ pending: PendingFrame) {
        pendingMainFrames.append(pending)
        guard !mainFlushScheduled else { return }
        mainFlushScheduled = true
        queue.asyncAfter(deadline: .now() + Self.mainCoalesceInterval) { [weak self] in
            self?.assumeIsolated { $0.flushMainFrames() }
        }
    }

    private func flushMainFrames() {
        mainFlushScheduled = false
        guard !pendingMainFrames.isEmpty else { return }
        let frames = pendingMainFrames
        pendingMainFrames.removeAll(keepingCapacity: true)

        let batch = Self.decodeForMain(frames)
        guard let delegate, !batch.isEmpty else { return }
        Task { @MainActor in
            for packet in batch {
                delegate.didGetPacket(publisher: self, packet: packet)
            }
        }
    }

    /// Decodes fresh packets that belong to no one yet and can move to the main actor.
    private static func decodeForMain(_ frames: [PendingFrame]) -> sending [SnagPacket] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var packets: [SnagPacket] = []
        packets.reserveCapacity(frames.count)
        for pending in frames {
            let packet: SnagPacket
            do {
                packet = try decoder.decode(SnagPacket.self, from: pending.json)
            } catch {
                Log.publisher.error("parse error: \(String(describing: error), privacy: .public)")
                continue
            }
            if packet.device?.deviceId == nil, let deviceId = pending.deviceId {
                if packet.device == nil {
                    packet.device = SnagDeviceModel()
                }
                packet.device?.deviceId = deviceId
            }
            if packet.project?.bundleId == nil, let bundleId = pending.bundleId {
                if packet.project == nil {
                    packet.project = SnagProjectModel()
                }
                packet.project?.bundleId = bundleId
            }
            packets.append(packet)
        }
        return packets
    }

    // MARK: - Sending

    private func send(frame: Data, toConnection connection: NWConnection) {
        guard connection.state == .ready else {
            evictConnection(connection, reason: "send_on_non_ready_connection")
            return
        }
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            guard let error else { return }
            self?.assumeIsolated { publisher in
                Log.publisher.error("Send failed (\(String(describing: connection.endpoint))): \(String(describing: error), privacy: .public)")
                publisher.evictConnection(connection, reason: "send_failed")
            }
        })
    }
}

// MARK: - SnagLegacyPublisherDelegate

extension SnagPublisher: SnagLegacyPublisherDelegate {
    nonisolated func legacyPublisher(_ publisher: SnagLegacyPublisher, didPromote connection: NWConnection, deviceId: String?, json: Data) {
        assumeIsolated { $0.takeOverLegacyConnection(connection, deviceId: deviceId, json: json) }
    }

    nonisolated func legacyPublisher(_ publisher: SnagLegacyPublisher, didFailWithError error: Error) {
        Log.publisher.error("Legacy publisher error: \(String(describing: error), privacy: .public)")
    }

    private func takeOverLegacyConnection(_ connection: NWConnection, deviceId: String?, json: Data) {
        Log.publisher.info("Taking over legacy connection from \(String(describing: connection.endpoint))")

        connections.append(connection)
        authenticatedConnections.insert(ObjectIdentifier(connection))
        validatedConnections.insert(ObjectIdentifier(connection))

        var bundleId: String?
        if let deviceId {
            do {
                let packet = try jsonDecoder.decode(SnagPacket.self, from: json)
                bundleId = packet.project?.bundleId
                if let bundleId {
                    connectionBundleIds[ObjectIdentifier(connection)] = bundleId
                }
                if let clientKey = SnagClientKey.make(deviceId: deviceId, bundleId: bundleId) {
                    deviceConnections[clientKey] = connection
                }
                _ = sendAuthSuccess(echoing: packet, deviceId: deviceId, to: connection)
            } catch {
                Log.publisher.error("parse error: \(String(describing: error), privacy: .public)")
            }
        }

        // The legacy publisher stops reading once it promotes, so this
        // publisher installs its own state handler and receive loop.
        connection.stateUpdateHandler = { [weak self] state in
            self?.assumeIsolated { publisher in
                switch state {
                case .failed(let error):
                    Log.publisher.error("Legacy Connection failed: \(String(describing: error), privacy: .public)")
                    publisher.evictConnection(connection, reason: "legacy_state_failed")
                case .cancelled:
                    publisher.removeConnection(connection)
                    connection.stateUpdateHandler = nil
                default:
                    break
                }
            }
        }

        receiveData(on: connection)
        forwardToMain(json: json, from: connection, deviceId: deviceId, bundleId: bundleId)
    }
}
