import Cocoa
import Combine

enum PacketFilterCategory: String, CaseIterable {
    case all = "All"
    /// Error statuses, requests with no response, and timeouts.
    case errors = "Errors"
    case api = "API"
    case media = "Media"

    var localizedName: String { rawValue.localized }

    func includes(_ packet: SnagPacket, now: Date) -> Bool {
        switch self {
        case .all: true
        case .errors: packet.hasFailed(now: now)
        case .api: packet.kind == .api
        case .media: packet.kind == .media
        }
    }
}

@MainActor
class PacketsViewModel: BaseListViewModel<SnagPacket>  {
    
    // MARK: - Debouncing for Performance
    private lazy var traffic = RefreshPacer { [weak self] in self?.refreshItems() }
    private var isUpdatePending = false
    private var lastUpdate: Date = .distantPast
    private let updateRateLimit: TimeInterval = 0.15 // 150ms throttle
    
    var categoryFilter: PacketFilterCategory = .all {
        didSet {
            self.refreshItems()
        }
    }
    
    var addressFilterTerm = "" {
        didSet {
            self.refreshItems()
        }
    }

    /// Nil shows every host.
    var hostFilter: String? {
        didSet { refreshItems() }
    }

    /// Requests per host, and per category among those that match the search and host.
    private(set) var hosts: [(host: String, count: Int)] = []
    private(set) var categoryCounts: [PacketFilterCategory: Int] = [:]
    private(set) var totalCount = 0
    private var timeoutRefresh: Task<Void, Never>?

    private var allPackets: [SnagPacket] {
        if let project = SnagController.shared.selectedProjectController,
           let device = project.selectedDeviceController {
            return device.packets
        } else {
            return SavedPacketStore.shared.savedPackets
        }
    }
    
    
    func register() {
        SnagController.shared.packetReceivedPublisher
            .filter { $0.log == nil }
            .sink { [weak self] _ in self?.traffic.request() }
            .store(in: &cancellables)

        SnagController.shared.packetUpdatedPublisher
            .sink { [weak self] _ in self?.traffic.request() }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(self, selector: #selector(self.refreshItems), name: SnagNotifications.didSelectProject, object: nil)

        NotificationCenter.default.addObserver(self, selector: #selector(self.refreshItems), name: SnagNotifications.didSelectDevice, object: nil)

        NotificationCenter.default.addObserver(self, selector: #selector(self.refreshItems), name: SnagNotifications.didSelectPacket, object: nil)

        // Observers for Saved Requests
        NotificationCenter.default.addObserver(self, selector: #selector(self.refreshItems), name: SnagNotifications.didSelectSavedPacket, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.refreshItems), name: SnagNotifications.didUpdateSavedPackets, object: nil)

        self.refreshItems()
    }


    var selectedItem: SnagPacket? {
        if let project = SnagController.shared.selectedProjectController,
           let device = project.selectedDeviceController {
            return device.selectedPacket
        } else {
            return SnagController.shared.selectedSavedPacket
        }
    }
    
    var selectedItemIndex: Int? {
        guard let selectedItem = self.selectedItem else { return nil }
        
        return self.items.firstIndex { $0 === selectedItem }
    }
    
    @objc func refreshItems() {
        // Skip if update already pending
        if isUpdatePending { return }
        
        let now = Date()
        let timeSinceLast = now.timeIntervalSince(lastUpdate)
        
        if timeSinceLast >= updateRateLimit {
            // Update immediately
            performRefresh()
            lastUpdate = Date()
        } else {
            // Schedule for later (at the end of the throttle window)
            isUpdatePending = true
            let delay = updateRateLimit - timeSinceLast
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                self.isUpdatePending = false
                self.performRefresh()
                self.lastUpdate = Date()
            }
        }
    }
    
    private func performRefresh() {
        let packets = allPackets
        let now = Date()
        totalCount = packets.count
        updateHosts(packets)
        let matching = filter(items: packets)
        categoryCounts = Dictionary(uniqueKeysWithValues: PacketFilterCategory.allCases.map { category in
            (category, matching.count { category.includes($0, now: now) })
        })
        items = matching.filter { categoryFilter.includes($0, now: now) }
        scheduleTimeoutRefresh(packets, now: now)
        onChange?()
    }

    private func updateHosts(_ packets: [SnagPacket]) {
        var counts: [String: Int] = [:]
        for host in packets.compactMap({ $0.requestInfo?.url?.extractDomain() }) { counts[host, default: 0] += 1 }
        hosts = counts.map { (host: $0.key, count: $0.value) }
            .sorted { ($1.count, $0.host) < ($0.count, $1.host) }
        if let hostFilter, counts[hostFilter] == nil { self.hostFilter = nil }
    }

    /// Nothing arrives when a request times out, so the error count has to be updated then.
    private func scheduleTimeoutRefresh(_ packets: [SnagPacket], now: Date) {
        timeoutRefresh?.cancel()
        let next = packets.filter { $0.requestInfo?.isAwaitingResponse == true && !$0.hasTimedOut(now: now) }
            .map { $0.startedAt.addingTimeInterval(SnagRequestInfo.responseTimeout) }.min()
        guard let next else { return }
        timeoutRefresh = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(next.timeIntervalSince(now) + 0.1))) != nil else { return }
            self?.refreshItems()
        }
    }

    /// The requests that match the search and the host.
    func filter(items: [SnagPacket]) -> [SnagPacket] {
        let term = RequestSearchTerm.parse(addressFilterTerm)
        guard term != nil || hostFilter != nil else { return items }
        return items.filter { packet in
            if let hostFilter, packet.requestInfo?.url?.extractDomain() != hostFilter { return false }
            return term.map(packet.matches) ?? true
        }
    }

    func clearPackets() {
        if let project = SnagController.shared.selectedProjectController,
           let device = project.selectedDeviceController {
            device.clear()
        } else {
            SavedPacketStore.shared.clearAll()
        }
        self.refreshItems()
    }
    
    var isSavedMode: Bool {
        return SnagController.shared.selectedProjectController == nil
    }
    
    func deletePacket(_ packet: SnagPacket) {
        if isSavedMode {
            SavedPacketStore.shared.delete(packet: packet)
            // No need to manually refresh here as we observer didUpdateSavedPackets
        }
    }
}
