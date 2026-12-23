import Foundation
import Combine

@MainActor
final class SettingsManager: ObservableObject {
    static let shared = SettingsManager()
    
    private let defaults = UserDefaults.standard
    
    @Published var appearanceMode: AppearanceMode {
        didSet {
            defaults.set(appearanceMode.rawValue, forKey: SnagConstants.appearanceModeKey)
            appearanceMode.apply()
        }
    }
    
    @Published var addressFilter: String {
        didSet {
            defaults.set(addressFilter, forKey: SnagConstants.addressFilterPersistenceKey)
        }
    }
    
    @Published var recentSearches: [String] {
        didSet {
            defaults.set(recentSearches, forKey: SnagConstants.recentSearchesKey)
        }
    }

    @Published var showOnlyLocalDevices: Bool {
        didSet {
            defaults.set(showOnlyLocalDevices, forKey: SnagConstants.showOnlyLocalDevicesKey)
        }
    }
    
    /// Collect logs from connected apps while the Logs tab is closed.
    @Published var keepsCollectingLogs: Bool {
        didSet {
            defaults.set(keepsCollectingLogs, forKey: SnagConstants.keepsCollectingLogsKey)
            SnagController.shared.updateLogStreaming()
        }
    }

    /// Let queries send captured requests again.
    @Published var allowsResendQueries: Bool {
        didSet {
            defaults.set(allowsResendQueries, forKey: SnagConstants.allowsResendQueriesKey)
        }
    }

    /// The address of a log search, with `{id}` for the request ID. Empty for none.
    @Published var serverLogTemplate: String {
        didSet {
            defaults.set(serverLogTemplate, forKey: SnagConstants.serverLogTemplateKey)
        }
    }

    /// Bundle ids of the apps, and sections, folded in the sidebar.
    @Published var collapsedSidebarItems: Set<String> {
        didSet {
            defaults.set(collapsedSidebarItems.sorted(), forKey: SnagConstants.collapsedSidebarItemsKey)
        }
    }

    private init() {
        self.appearanceMode = defaults.string(forKey: SnagConstants.appearanceModeKey).flatMap(AppearanceMode.init) ?? .auto
        self.addressFilter = defaults.string(forKey: SnagConstants.addressFilterPersistenceKey) ?? ""
        self.recentSearches = defaults.stringArray(forKey: SnagConstants.recentSearchesKey) ?? []
        self.showOnlyLocalDevices = defaults.bool(forKey: SnagConstants.showOnlyLocalDevicesKey)
        self.keepsCollectingLogs = defaults.bool(forKey: SnagConstants.keepsCollectingLogsKey)
        self.allowsResendQueries = defaults.bool(forKey: SnagConstants.allowsResendQueriesKey)
        self.serverLogTemplate = defaults.string(forKey: SnagConstants.serverLogTemplateKey) ?? ""
        self.collapsedSidebarItems = Set(defaults.stringArray(forKey: SnagConstants.collapsedSidebarItemsKey) ?? [])
    }
    
    func toggleSidebarItem(_ key: String) {
        setSidebarItem(key, collapsed: !collapsedSidebarItems.contains(key))
    }

    func setSidebarItem(_ key: String, collapsed: Bool) {
        if collapsed {
            collapsedSidebarItems.insert(key)
        } else {
            collapsedSidebarItems.remove(key)
        }
    }

    // Helper to add search and keep it within limits
    func addRecentSearch(_ text: String) {
        var current = recentSearches
        current.removeAll { $0 == text }
        current.insert(text, at: 0)
        
        if current.count > 10 {
            current = Array(current.prefix(10))
        }
        
        recentSearches = current
    }
    
    func removeRecentSearch(_ text: String) {
        recentSearches.removeAll { $0 == text }
    }
    
    func clearRecentSearches() {
        recentSearches = []
    }
}
