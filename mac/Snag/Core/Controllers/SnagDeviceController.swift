import Cocoa

@MainActor
class SnagDeviceController: NSObject, ObservableObject {

    var deviceId: String?
    var clientKey: String?
    var deviceName: String?
    var deviceDescription: String?
    
    @Published var packets: [SnagPacket] = []
    @Published var rnLogs: [SnagLog] = []
    @Published var appLogs: [SnagLog] = []
    @Published var systemLogs: [SnagLog] = []
    @Published var otherLogs: [SnagLog] = []
    
    // Combined view of all log categories, sorted by timestamp.
    // Rebuilt lazily so the O(n log n) sort only runs when logs actually changed,
    // not on every access (LogsViewModel polls this every 200 ms during streaming).
    private var _cachedLogs: [SnagLog] = []
    private var _logsDirty = false
    private var receivedLogCount = 0
    var logs: [SnagLog] {
        if _logsDirty {
            _cachedLogs = (rnLogs + appLogs + systemLogs + otherLogs)
                .sorted { ($0.timestamp, $0.arrival) < ($1.timestamp, $1.arrival) }
            _logsDirty = false
        }
        return _cachedLogs
    }
    
    @Published var appInfo: SnagAppInfo?
    /// Nil until the app connects to this run of Snag.
    @Published private(set) var supportsMocks: Bool?
    /// Nil until the app connects to this run of Snag.
    @Published private(set) var supportsSimulation: Bool?
    /// Nil until the app connects to this run of Snag.
    @Published private(set) var supportsScreenshots: Bool?
    /// Which start of the app is connected. Nil from an older SDK.
    private(set) var launchId: String?
    @Published var hostName: String?
    @Published var ipAddress: String?
    @Published var hostMachine: String?
    private var lastAppInfoRequest: Date = .distantPast
    
    // Optimization: O(1) Lookup
    private var packetIds = Set<String>()
    private var mediaCount = 0
    private var streams = MediaStreams()
    
    /// Set with the Pause button in the Logs tab.
    @Published var isLogsPaused = false
    /// Whether the app sends its logs. `SnagController.updateLogStreaming` decides.
    private(set) var isStreamingLogs = false

    func setStreamingLogs(_ isOn: Bool) {
        guard isOn != isStreamingLogs else { return }
        isStreamingLogs = isOn
        sendStreamingControl()
    }
    
    @Published var isAuthenticated: Bool = true

    @Published private(set) var isConnected = false
    /// Nil when the app has not connected to this run of Snag.
    @Published private(set) var disconnectedAt: Date?

    /// Requests that failed while this device was not on screen.
    @Published private(set) var unseenFailures: Set<String> = []

    func setConnected(_ connected: Bool, now: Date = Date()) {
        guard connected != isConnected else { return }
        isConnected = connected
        disconnectedAt = connected ? nil : now
    }

    func noteUnseenFailure(packetId: String) {
        guard !unseenFailures.contains(packetId) else { return }
        unseenFailures.insert(packetId)
    }

    func markFailuresSeen() {
        guard !unseenFailures.isEmpty else { return }
        unseenFailures.removeAll()
    }
    
    @Published private(set) var selectedPacket: SnagPacket?
    
    func select(packet: SnagPacket?) {
        self.selectedPacket = packet
        self.notifyPacketSelection()
    }
    
    func notifyPacketSelection() {
        NotificationCenter.default.post(name: SnagNotifications.didSelectPacket, object: nil)
    }
    
    private let maxRNItems = 2_000
    private let maxAppItems = 2_000
    private let maxSystemItems = 1_000
    private let maxOtherItems = 1_000
    
    @discardableResult
    func addPacket(newPacket: SnagPacket) -> Bool {

        
        if self.deviceName == nil {
            self.deviceName = newPacket.device?.deviceName
        }
        if self.deviceDescription == nil {
            self.deviceDescription = newPacket.device?.deviceDescription
        }
        if self.hostName == nil {
            self.hostName = newPacket.device?.hostName
        }
        if self.ipAddress == nil {
            self.ipAddress = newPacket.device?.ipAddress
        }
        if self.hostMachine == nil {
            self.hostMachine = newPacket.device?.hostMachine
        }

        if newPacket.control?.type == "auth_success" {
            self.isAuthenticated = true
            return true
        } else if newPacket.requestInfo != nil || newPacket.log != nil {
             // If we are receiving normal data packets, we MUST be authenticated
             // because the publisher only sends data for authenticated connections.
             if !self.isAuthenticated {
                 self.isAuthenticated = true
             }
        }

        
        if self.appInfo == nil && newPacket.control == nil && Date().timeIntervalSince(lastAppInfoRequest) > 5.0 {
            self.requestAppInfo()
            self.lastAppInfoRequest = Date()
        }
        
        if let control = newPacket.control {
            self.handleControl(control)
            return true
        }
        
        if var log = newPacket.log {
            if self.isStreamingLogs {
                receivedLogCount += 1
                log.arrival = receivedLogCount
                let category = log.getCategory(detectedAppTag: self.appInfo?.bundleId)
                
                switch category {
                case .rn:
                    self.rnLogs.append(log)
                    if self.rnLogs.count > maxRNItems { self.rnLogs.removeFirst() }
                case .app:
                    self.appLogs.append(log)
                    if self.appLogs.count > maxAppItems { self.appLogs.removeFirst() }
                case .system:
                    self.systemLogs.append(log)
                    if self.systemLogs.count > maxSystemItems { self.systemLogs.removeFirst() }
                case .other:
                    self.otherLogs.append(log)
                    if self.otherLogs.count > maxOtherItems { self.otherLogs.removeFirst() }
                }
                _logsDirty = true
            }
            return true
        }
        
        if newPacket.requestInfo == nil {
            return true
        }
        
        if let packetId = newPacket.packetId {
            if self.packetIds.contains(packetId) {
                // Update existing
                if let index = self.packets.firstIndex(where: { $0.packetId == packetId }) {
                    let packet = self.packets[index]
                    if packet.kind == .media { mediaCount -= 1 }
                    packet.requestInfo = newPacket.requestInfo
                    if packet.kind == .media { mediaCount += 1 }
                    findStream(of: packet)
                    dropOldest()
                    return false
                }
            }
        }
        
        self.packets.append(newPacket)
        if let packetId = newPacket.packetId {
            self.packetIds.insert(packetId)
        }
        
        if newPacket.kind == .media { mediaCount += 1 }
        findStream(of: newPacket)
        dropOldest()
        
        if self.packets.count == 1 {
            
            self.selectedPacket = self.packets.first
        }
        
        return true
    }
    
    private func findStream(of packet: SnagPacket) {
        guard packet.kind == .media, let info = packet.requestInfo else { return }
        packet.stream = streams.stream(of: info)
    }

    private func dropOldest() {
        if mediaCount > RequestLimit.media { dropFirst { $0.kind == .media } }
        if packets.count - mediaCount > RequestLimit.requests { dropFirst { $0.kind != .media } }
    }

    private func dropFirst(where isDropped: (SnagPacket) -> Bool) {
        guard let index = packets.firstIndex(where: isDropped) else { return }
        let removed = packets.remove(at: index)
        if removed.kind == .media { mediaCount -= 1 }
        if let id = removed.packetId { packetIds.remove(id) }
    }

    /// Adds requests an earlier run captured, before the ones this run has.
    func restore(_ restored: [SnagPacket]) {
        var mediaRoom = max(0, RequestLimit.media - mediaCount)
        var room = max(0, RequestLimit.requests - (packets.count - mediaCount))
        var kept: [SnagPacket] = []
        for packet in restored.reversed() {
            guard let id = packet.packetId, !packetIds.contains(id) else { continue }
            if packet.kind == .media {
                guard mediaRoom > 0 else { continue }
                mediaRoom -= 1
                mediaCount += 1
            } else {
                guard room > 0 else { continue }
                room -= 1
            }
            packetIds.insert(id)
            kept.append(packet)
        }
        kept.reverse()
        kept.forEach(findStream)
        packets.insert(contentsOf: kept, at: 0)
    }

    /// Also deletes this app's requests from the history on disk.
    func clear() {
        if let clientKey { TrafficHistory.shared.forget(clientKey: clientKey) }
        self.packets.removeAll()
        self.packetIds.removeAll()
        mediaCount = 0
        streams = MediaStreams()
        markFailuresSeen()
        clearLogs()
        self.select(packet: nil)
    }

    func clearLogs() {
        self.rnLogs.removeAll()
        self.appLogs.removeAll()
        self.systemLogs.removeAll()
        self.otherLogs.removeAll()
        self._cachedLogs.removeAll()
        self._logsDirty = false
        NotificationCenter.default.post(name: SnagNotifications.didClearLogs, object: self)
    }
    
    private func handleControl(_ control: SnagControl) {
        switch control.type {
        case "hello":
            self.supportsMocks = control.appInfo?.supportsMocks ?? false
            self.supportsSimulation = control.appInfo?.supportsSimulation ?? false
            self.supportsScreenshots = control.appInfo?.supportsScreenshots ?? false
            self.launchId = control.appInfo?.launchId
            if let clientKey {
                BreakRun.shared.appConnected(clientKey: clientKey, launchId: launchId)
                MockStore.shared.appConnected(clientKey: clientKey)
                SimulationStore.shared.appConnected(clientKey: clientKey)
            }
        case "appInfoResponse":
            if self.appInfo != control.appInfo {
                self.appInfo = control.appInfo
                // Notify parent project controller to propagate bundleId
                NotificationCenter.default.post(
                    name: SnagNotifications.didUpdateAppInfo,
                    object: self,
                    userInfo: ["bundleId": control.appInfo?.bundleId as Any]
                )
            }
        case "screenshot":
            if let clientKey, let screenshot = control.screenshot { StoryRecorder.shared.receive(screenshot, from: clientKey) }
        case "logStreamingStatusRequest":
            self.sendStreamingControl()
            if self.appInfo == nil {
                self.requestAppInfo()
            }
        default:
            break
        }
    }
    
    func requestAppInfo() {

        let control = SnagControl(type: "appInfoRequest")
        self.sendControl(control)
    }
    
    private func sendStreamingControl() {
        let control = SnagControl(type: "logStreamingControl", shouldStreamLogs: self.isStreamingLogs)
        self.sendControl(control)
    }
    
    private func sendControl(_ control: SnagControl) {
        guard let clientKey = self.clientKey else { return }
        let packet = SnagPacket()
        packet.control = control
        SnagController.shared.publisher.send(packet: packet, toClientKey: clientKey)
    }
}
