import Cocoa
import Combine


struct SnagNotifications {

    static let didSelectProject = NSNotification.Name("DidSelectProject")
    static let didSelectDevice = NSNotification.Name("DidSelectDevice")
    static let didClearLogs = NSNotification.Name("DidClearLogs")
    static let didSelectPacket = NSNotification.Name("DidSelectPacket")
    static let didSelectSavedPacket = NSNotification.Name("DidSelectSavedPacket") // New notification for saved packets
    static let didUpdateSavedPackets = NSNotification.Name("DidUpdateSavedPackets") // New notification for list updates
    static let didUpdateAppInfo = NSNotification.Name("DidUpdateAppInfo") // For bundleId propagation
    static let didChangeSecretVisibility = NSNotification.Name("DidChangeSecretVisibility")
    // Composer
    static let didOpenDraft = NSNotification.Name("DidOpenDraft")
    static let didCloseDraft = NSNotification.Name("DidCloseDraft")
    static let didUpdateDrafts = NSNotification.Name("DidUpdateDrafts")
    static let didFinishDraftRun = NSNotification.Name("DidFinishDraftRun")
}

@MainActor
class SnagController: NSObject, SnagPublisherDelegate, ObservableObject {
    
    static let shared = SnagController()

    @Published var route: MainContentRoute = .network {
        didSet {
            if route != .logs { projectControllers.flatMap(\.deviceControllers).forEach { $0.isLogsPaused = false } }
            updateLogStreaming()
            markOpenDeviceSeen()
        }
    }
    @Published var projectControllers: [SnagProjectController] = []
    @Published var selectedProjectController: SnagProjectController? {
        didSet {
            NotificationCenter.default.post(name: SnagNotifications.didSelectProject, object: nil)
            updateLogStreaming()
            markOpenDeviceSeen()
        }
    }
    // New property for saved request selection
    @Published var selectedSavedPacket: SnagPacket? {
        didSet {
            NotificationCenter.default.post(name: SnagNotifications.didSelectSavedPacket, object: nil)
        }
    }
    
    @Published var isSecurityEnabled: Bool = SnagConfiguration.isSecurityEnabled

    /// Apps connected right now, by client key.
    @Published private(set) var connectedClients: Set<String> = []

    /// The request the list still has to scroll to. The list clears it once the request's row is there.
    var packetIdToReveal: String?

    let packetReceivedPublisher = PassthroughSubject<SnagPacket, Never>()
    let packetUpdatedPublisher = PassthroughSubject<SnagPacket, Never>()

    // Fast O(1) lookup for the hot per-packet path.
    private var deviceIndex: [String: (project: SnagProjectController, device: SnagDeviceController)] = [:]

    let publisher = SnagPublisher()
    
    override init() {
        
        super.init()
        self.publisher.startPublishing(delegate: self)

        NotificationCenter.default.addObserver(self, selector: #selector(handleDeviceSelection), name: SnagNotifications.didSelectDevice, object: nil)

        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(handleSystemWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    
    @objc private func handleDeviceSelection() {
        self.updateLogStreaming()
        self.markOpenDeviceSeen()
    }

    @objc private func handleSystemWake() {
        // Delegate to the publisher, which coordinates with NWPathMonitor so
        // we relist on the *current* network rather than racing the OS bring-up.
        publisher.handleSystemWake()
    }
    
    /// How long logs keep coming after a tool or script asks for them.
    static let logCollectionTime: TimeInterval = 30 * 60
    private var logsWantedUntil = Date.distantPast
    private var logCollectionEnd: Task<Void, Never>?

    /// Whether apps send their logs while the Logs tab is closed.
    var isCollectingLogs: Bool { SettingsManager.shared.keepsCollectingLogs || Date() < logsWantedUntil }

    func collectLogsForAWhile() {
        logsWantedUntil = Date().addingTimeInterval(Self.logCollectionTime)
        updateLogStreaming()
        logCollectionEnd?.cancel()
        logCollectionEnd = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(Self.logCollectionTime))) != nil else { return }
            self?.updateLogStreaming()
        }
    }

    func updateLogStreaming() {
        let collectsAll = isCollectingLogs
        for project in projectControllers {
            for device in project.deviceControllers {
                let isOpen = route == .logs && project == selectedProjectController && device == project.selectedDeviceController
                device.setStreamingLogs((isOpen || collectsAll) && !device.isLogsPaused)
            }
        }
    }

    /// A captured request, whichever app and device sent it.
    func packet(id: String) -> SnagPacket? {
        for device in projectControllers.flatMap(\.deviceControllers) {
            if let packet = device.packets.last(where: { $0.id == id }) { return packet }
        }
        return nil
    }

    /// The device whose requests are on screen.
    private var openDevice: SnagDeviceController? {
        route == .network ? selectedProjectController?.selectedDeviceController : nil
    }

    private func markOpenDeviceSeen() {
        openDevice?.markFailuresSeen()
    }

    private func noteFailure(_ packet: SnagPacket) {
        guard let packetId = packet.packetId, packet.hasFailed(now: Date()),
              let clientKey = packet.clientKey,
              let device = knownDevice(clientKey: clientKey)?.device, device !== openDevice
        else { return }
        device.noteUnseenFailure(packetId: packetId)
    }

    func didChangeConnections(publisher: SnagPublisher, clientKeys: Set<String>) {
        updateConnections(clientKeys)
    }

    func updateConnections(_ clientKeys: Set<String>) {
        for (clientKey, entry) in deviceIndex {
            entry.device.setConnected(clientKeys.contains(clientKey))
        }
        connectedClients = clientKeys
        BreakRun.shared.connectionsChanged(clientKeys)
    }

    func didGetPacket(publisher: SnagPublisher, packet: SnagPacket) {
        receive(packet)
    }

    func receive(_ packet: SnagPacket) {
        if self.addPacket(newPacket: packet) {
            self.packetReceivedPublisher.send(packet)
            self.checkInitialSelection(packet)
        } else {
            self.packetUpdatedPublisher.send(packet)
        }
        noteFailure(packet)
        BreakRun.shared.record(packet)

        // A fixture holds what the app received.
        if packet.requestInfo?.resentFrom == nil { FixtureCaptureService.shared.record(packet) }
        TrafficHistory.shared.record(packet)
        APIChangeWatcher.shared.record(packet)

        // Ensure log streaming state is correct for new devices
        if packet.device != nil {
            updateLogStreaming()
        }
    }
    
    @discardableResult
    func addPacket(newPacket: SnagPacket) -> Bool {

        // 1. Prioritize finding an existing device controller across all projects.
        let clientKey = newPacket.clientKey

        // 1a. Direct match on the app and device via O(1) dictionary lookup.
        if let key = clientKey, let entry = deviceIndex[key] {
            let projectController = entry.project
            let existingDeviceController = entry.device

            // Force update device metadata if it's currently missing or generic
            if let deviceModel = newPacket.device {
                if existingDeviceController.deviceName == nil || existingDeviceController.deviceName == "Unknown Device" {
                    existingDeviceController.deviceName = deviceModel.deviceName
                }
                if existingDeviceController.deviceDescription == nil {
                    existingDeviceController.deviceDescription = deviceModel.deviceDescription
                }
            }

            // Update project name and app icon if they are currently "Unknown" or nil
            if let newProjectName = newPacket.project?.projectName,
               (projectController.projectName == nil || projectController.projectName == "Unknown" || projectController.projectName != newProjectName) {
                projectController.projectName = newProjectName
            }

            if let newAppIcon = newPacket.project?.appIcon, (projectController.appIcon == nil || projectController.appIcon != newAppIcon) {
                projectController.appIcon = newAppIcon
            }

            return projectController.addPacket(newPacket: newPacket)
        }

        // 2. Fallback to Bundle ID matching (project count is small)
        var matchedProject: SnagProjectController?
        if let newBundleId = newPacket.project?.bundleId {
            for projectController in self.projectControllers where projectController.bundleId == newBundleId {
                // Update project name and app icon if they are currently "Unknown" or nil
                if let newProjectName = newPacket.project?.projectName,
                   (projectController.projectName == nil || projectController.projectName == "Unknown" || projectController.projectName != newProjectName) {
                    projectController.projectName = newProjectName
                }

                if let newAppIcon = newPacket.project?.appIcon, (projectController.appIcon == nil || projectController.appIcon != newAppIcon) {
                    projectController.appIcon = newAppIcon
                }
                matchedProject = projectController
                break
            }
        }

        // 3. Fallback to Project Name matching
        if matchedProject == nil {
            for projectController in self.projectControllers {
                if projectController.projectName == newPacket.project?.projectName,
                   projectController.bundleId == nil || projectController.bundleId == newPacket.project?.bundleId {
                    matchedProject = projectController
                    break
                }
            }
        }

        let projectController: SnagProjectController
        let isNewProject: Bool
        if let existing = matchedProject {
            projectController = existing
            isNewProject = false
        } else {
            // 4. Create New Project Controller
            projectController = SnagProjectController()
            projectController.projectName = (newPacket.project?.projectName == nil || newPacket.project?.projectName?.isEmpty == true) ? "Unknown" : newPacket.project?.projectName
            isNewProject = true
        }

        let result = projectController.addPacket(newPacket: newPacket)

        if isNewProject {
            self.projectControllers.append(projectController)
            if self.projectControllers.count == 1 {
                self.selectedProjectController = self.projectControllers.first
            }
        }

        // Register the (possibly new) device in the index for future O(1) lookups.
        if let key = clientKey, deviceIndex[key] == nil,
           let device = projectController.deviceControllers.first(where: { $0.clientKey == key }) {
            objectWillChange.send()
            deviceIndex[key] = (projectController, device)
            device.setConnected(connectedClients.contains(key))
        }

        return result
    }
    
    
    /// Brings back requests an earlier run kept, oldest first, creating their apps and devices as needed.
    func restore(_ records: [TrafficRecord]) {
        let byClient = Dictionary(grouping: records, by: \.clientKey)
        let latestFirst = byClient.sorted { lhs, rhs in
            (lhs.value.last?.receivedAt ?? .distantPast) > (rhs.value.last?.receivedAt ?? .distantPast)
        }
        for (clientKey, records) in latestFirst {
            let packets = records.map { $0.makePacket() }
            if knownDevice(clientKey: clientKey) == nil, let newest = packets.last {
                addPacket(newPacket: newest)
            }
            knownDevice(clientKey: clientKey)?.device.restore(packets)
        }
        NotificationCenter.default.post(name: SnagNotifications.didSelectPacket, object: nil)
    }

    /// Removes every request and log from the window and from the history on disk.
    func clearAllTraffic() async throws {
        projectControllers.flatMap(\.deviceControllers).forEach { $0.clear() }
        try await TrafficHistory.shared.eraseAll()
        NotificationCenter.default.post(name: SnagNotifications.didSelectPacket, object: nil)
    }

    /// Takes a disconnected device off the list and deletes its requests, on disk too.
    func remove(_ device: SnagDeviceController, from project: SnagProjectController) {
        guard !device.isConnected else { return }
        device.clear()
        if let clientKey = device.clientKey { deviceIndex[clientKey] = nil }
        project.remove(device)
        guard project.deviceControllers.isEmpty else {
            objectWillChange.send()
            NotificationCenter.default.post(name: SnagNotifications.didSelectPacket, object: nil)
            return
        }
        projectControllers.removeAll { $0 === project }
        if selectedProjectController === project {
            selectedProjectController = projectControllers.first
        }
        NotificationCenter.default.post(name: SnagNotifications.didSelectPacket, object: nil)
    }

    func open(_ device: SnagDeviceController, in project: SnagProjectController) {
        selectProject(project)
        project.selectedDeviceController = device
        device.notifyPacketSelection()
    }

    /// The first request of the open device is selected by itself.
    private func checkInitialSelection(_ packet: SnagPacket) {
        guard let device = selectedProjectController?.selectedDeviceController,
              device.packets.count == 1, device.packets.first === packet else { return }
        device.notifyPacketSelection()
    }
    
    /// The project and device a client key has been seen with.
    func knownDevice(clientKey: String) -> (project: SnagProjectController, device: SnagDeviceController)? {
        deviceIndex[clientKey]
    }

    // MARK: - Route helpers

    func selectProject(_ project: SnagProjectController?) {
        self.selectedProjectController = project
        if self.route == .saved || self.route == .compose {
            self.route = .network
        }
    }

    enum RevealError: Error, LocalizedError {
        case notFound(String)

        var errorDescription: String? {
            switch self {
            case .notFound(let id):
                "Snag has no captured request with id \(id). It keeps the last 2,000 requests per app. Turn on Capture › Keep Traffic After Quit to open links to requests from earlier runs."
            }
        }
    }

    /// Selects the project, device and request that hold `packetId` and shows the network view.
    func reveal(packetId: String) throws(RevealError) {
        for project in projectControllers {
            for device in project.deviceControllers {
                guard let packet = device.packets.last(where: { $0.id == packetId }) else { continue }
                route = .network
                selectedProjectController = project
                project.selectedDeviceController = device
                device.select(packet: packet)
                packetIdToReveal = packet.id
                NotificationCenter.default.post(name: .revealPacket, object: nil)
                return
            }
        }
        throw .notFound(packetId)
    }

    func selectSaved() {
        self.selectedProjectController = nil
        self.route = .saved
        NotificationCenter.default.post(name: SnagNotifications.didSelectPacket, object: nil)
    }

    func selectCompose() {
        self.route = .compose
    }

    // Unified Accessor for Current Packet (Live or Saved)
    var currentSelectedPacket: SnagPacket? {
        if let project = selectedProjectController,
           let device = project.selectedDeviceController {
            return device.selectedPacket
        } else {
            return selectedSavedPacket
        }
    }
    
}
