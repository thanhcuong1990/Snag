import SwiftUI
import Combine

enum SortOrder {
    case ascending   // Oldest first
    case descending  // Newest first
}

@MainActor
class PacketsViewModelWrapper: ObservableObject {
    @Published var items: [SnagPacket] = []
    @Published var selectedPacket: SnagPacket? = nil
    @Published var addressFilter: String = ""
    @Published var selectedCategory: PacketFilterCategory = .all
    @Published var sortOrder: SortOrder = .descending  // Default: newest first
    @Published var isSavedMode: Bool = false
    @Published var selectedHost: String?
    @Published private(set) var hosts: [(host: String, count: Int)] = []
    @Published private(set) var categoryCounts: [PacketFilterCategory: Int] = [:]
    @Published private(set) var totalCount = 0
    @Published private(set) var timeline = RequestTimeline([])

    private var viewModel: PacketsViewModel?
    private var cancellables = Set<AnyCancellable>()
    private let updateSignal = PassthroughSubject<Void, Never>()

    init(viewModel: PacketsViewModel?) {
        self.viewModel = viewModel
        self.addressFilter = viewModel?.addressFilterTerm ?? ""
        self.selectedCategory = viewModel?.categoryFilter ?? .all
        
        // Initial sync
        self.syncData()

        // Throttled updates for performance
        updateSignal
            .throttle(for: .milliseconds(50), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] in
                self?.syncData()
            }
            .store(in: &cancellables)

        viewModel?.onChange = { [weak self] in
            self?.updateSignal.send()
        }
    }

    private func syncData() {
        let rawItems = viewModel?.items ?? []
        self.items = sortItems(rawItems)
        self.selectedPacket = viewModel?.selectedItem
        self.isSavedMode = viewModel?.isSavedMode ?? false
        self.hosts = viewModel?.hosts ?? []
        self.categoryCounts = viewModel?.categoryCounts ?? [:]
        self.totalCount = viewModel?.totalCount ?? 0
        self.selectedHost = viewModel?.hostFilter
        self.timeline = RequestTimeline(items.map {
            .init(id: $0.id, start: $0.startedAt, end: $0.requestInfo?.endDate)
        })
    }

    func update() {
        updateSignal.send()
    }
    
    func updateFilters() {
        viewModel?.addressFilterTerm = addressFilter
        viewModel?.categoryFilter = selectedCategory
        viewModel?.hostFilter = selectedHost
    }

    func clearFilters() {
        SearchViewModel.shared.searchText = ""
        addressFilter = ""
        selectedCategory = .all
        selectedHost = nil
        updateFilters()
    }
    
    func clearPackets() {
        viewModel?.clearPackets()
    }
    
    func deletePacket(_ packet: SnagPacket) {
        viewModel?.deletePacket(packet)
    }
    
    func sort(_ order: SortOrder) {
        sortOrder = order
        update()
    }
    
    func adjacentPacket(offset: Int) -> SnagPacket? {
        guard !items.isEmpty else { return nil }
        if let current = selectedPacket, let idx = items.firstIndex(where: { $0 === current }) {
            let next = idx + offset
            guard next >= 0 && next < items.count else { return nil }
            return items[next]
        }
        return offset > 0 ? items.first : items.last
    }

    private func sortItems(_ items: [SnagPacket]) -> [SnagPacket] {
        return items.sorted { a, b in
            let dateA = a.requestInfo?.startDate ?? Date.distantPast
            let dateB = b.requestInfo?.startDate ?? Date.distantPast
            
            switch sortOrder {
            case .ascending:
                return dateA < dateB
            case .descending:
                return dateB < dateA
            }
        }
    }
}
