import SwiftUI
import Combine

@MainActor
class SearchViewModel: ObservableObject {
    static let shared = SearchViewModel()
    
    @Published var searchText: String = "" {
        didSet {
            SettingsManager.shared.addressFilter = searchText
        }
    }
    @Published var recentSearches: [String] = [] {
        didSet {
            SettingsManager.shared.recentSearches = recentSearches
        }
    }
    
    // Indicates if we should show the suggestions/recent list
    @Published var showSuggestions: Bool = false
    
    // List of suggested domains from traffic
    @Published var suggestions: [String] = []

    private var cancellables = Set<AnyCancellable>()
    
    var onApplyFilter: ((String) -> Void)?
    
    init() {
        self.searchText = SettingsManager.shared.addressFilter
        self.recentSearches = SettingsManager.shared.recentSearches
        
        // Debounce logic
        $searchText
            .removeDuplicates()
            .debounce(for: .seconds(0.3), scheduler: RunLoop.main)
            .sink { [weak self] text in
                self?.performDebouncedSearch(text)
            }
            .store(in: &cancellables)
    }
    
    func performDebouncedSearch(_ text: String) {
        // Filter traffic domains for suggestions
        if text.isEmpty {
            suggestions = []
        } else {
            let activeDomains = getActiveDomains()
            suggestions = activeDomains.filter { $0.localizedCaseInsensitiveContains(text) }
        }
        
        // Apply to main app
        onApplyFilter?(text)
    }
    
    func submitSearch() {
        let text = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            addToRecents(text)
        }
        // Trigger immediate update if desired by user interaction, bypassing debounce?
        // The prompt says "Selecting a recent search autofills addressFilter and triggers a search."
        performDebouncedSearch(searchText) 
    }
    
    func selectRecentSearch(_ text: String) {
        searchText = text
        submitSearch()
        showSuggestions = false
    }
    
    private func addToRecents(_ text: String) {
        SettingsManager.shared.addRecentSearch(text)
        self.recentSearches = SettingsManager.shared.recentSearches
    }
    
    func deleteRecent(_ text: String) {
        SettingsManager.shared.removeRecentSearch(text)
        self.recentSearches = SettingsManager.shared.recentSearches
    }
    
    func clearAllRecents() {
        SettingsManager.shared.clearRecentSearches()
        self.recentSearches = SettingsManager.shared.recentSearches
    }
    
    // Cache: rebuilding the domain map per keystroke is wasteful — packets change
    // far less often than the search text. Key on (device, packet count) so the cache
    // invalidates automatically when packets are added/removed or the device switches.
    private var domainCache: (clientKey: String?, packetCount: Int, domains: [String])?

    private func getActiveDomains() -> [String] {
        let device = SnagController.shared.selectedProjectController?.selectedDeviceController
        let packets = device?.packets ?? []
        let clientKey = device?.clientKey

        if let cache = domainCache,
           cache.clientKey == clientKey,
           cache.packetCount == packets.count {
            return cache.domains
        }

        var counts: [String: Int] = [:]
        for packet in packets {
            guard let urlString = packet.requestInfo?.url,
                  let domain = urlString.extractDomain() else { continue }
            let main = domain.mainDomain()
            counts[main, default: 0] += 1
        }

        let domains = counts.keys.sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }
        domainCache = (clientKey, packets.count, domains)
        return domains
    }
}
