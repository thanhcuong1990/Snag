import SwiftUI
import Combine

enum SortOrder {
    case ascending   // Oldest first
    case descending  // Newest first
}

@MainActor
class PacketsViewModelWrapper: ObservableObject {
    @Published var items: [SnagPacket] = []
    /// `items` as the list shows them, with the requests of one video in one row.
    @Published private(set) var rows: [RequestListRow] = []
    private var expandedStreams = Set<String>()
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
        updateRows()
    }

    private func updateRows() {
        // Each failure counts by itself.
        rows = selectedCategory == .errors ? items.map { .request($0, isInStream: false) }
            : RequestListRow.rows(items, order: sortOrder, expanded: expandedStreams)
    }

    func toggle(_ stream: StreamGroup) {
        expandedStreams.formSymmetricDifference([stream.id])
        updateRows()
    }

    /// Opens the row of the video that hides `packet`.
    func uncover(_ packet: SnagPacket) {
        guard let stream = packet.stream, !rows.contains(where: { $0.id == packet.id }) else { return }
        expandedStreams.insert(stream)
        updateRows()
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
        let step = offset > 0 ? 1 : -1
        let selected = selectedPacket.flatMap { packet in rows.firstIndex { $0.holds(packet) } }
        var index = selected.map { $0 + step } ?? (offset > 0 ? 0 : rows.count - 1)
        while rows.indices.contains(index) {
            if case .request(let packet, _) = rows[index] { return packet }
            index += step
        }
        return nil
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
