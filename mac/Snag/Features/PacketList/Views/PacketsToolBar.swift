import SwiftUI

struct PacketsToolBar: View {
    @ObservedObject var viewModelWrapper: PacketsViewModelWrapper
    @ObservedObject var languageManager = LanguageManager.shared
    var isAddressFilterFocused: FocusState<Bool>.Binding
    @ObservedObject private var searchViewModel = SearchViewModel.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SearchField(
                    prompt: "Search URL, headers, body… (url: for URL only)".localized,
                    text: $searchViewModel.searchText, focus: isAddressFilterFocused,
                    onSubmit: searchViewModel.submitSearch)
                hostMenu
                sortMenu
            }
            .toolbarRow()

            HStack(spacing: 2) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(PacketFilterCategory.allCases, id: \.self, content: categoryButton)
                    }
                }
                InsightsButton()
                SimulationButton()
                MocksButton()
                SecretsButton()
                ToolbarIconButton(title: "Export the Listed Requests as HAR…".localized, icon: "square.and.arrow.up") {
                    HARExport.save(viewModelWrapper.items, name: viewModelWrapper.items.first?.project?.projectName)
                }
                .disabled(viewModelWrapper.items.isEmpty)
                ToolbarIconButton(
                    title: viewModelWrapper.isSavedMode ? "Delete All Saved Requests".localized : "Clear Requests (⌘K)".localized,
                    icon: "trash", action: viewModelWrapper.clearPackets)
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(viewModelWrapper.totalCount == 0)
            }
            .toolbarRow()
        }
        .overlay(alignment: .bottom) { Color.separator.frame(height: 1) }
        .onAppear {
            viewModelWrapper.addressFilter = searchViewModel.searchText
            viewModelWrapper.updateFilters()
            searchViewModel.onApplyFilter = { text in
                viewModelWrapper.addressFilter = text
                viewModelWrapper.updateFilters()
            }
        }
    }

    private var hostMenu: some View {
        ToolbarMenu(title: viewModelWrapper.selectedHost ?? "All Hosts".localized,
                    isActive: viewModelWrapper.selectedHost != nil) {
            Picker("Host".localized, selection: Binding(
                get: { viewModelWrapper.selectedHost },
                set: {
                    viewModelWrapper.selectedHost = $0
                    viewModelWrapper.updateFilters()
                })) {
                Text("All Hosts".localized).tag(String?.none)
                Divider()
                ForEach(viewModelWrapper.hosts, id: \.host) { item in
                    Text("\(item.host) (\(item.count))").tag(String?.some(item.host))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .help("Show one host".localized)
    }

    private var sortMenu: some View {
        ToolbarMenu(title: (viewModelWrapper.sortOrder == .descending ? "Newest First" : "Oldest First").localized) {
            Picker("Sort".localized, selection: Binding(
                get: { viewModelWrapper.sortOrder }, set: { viewModelWrapper.sort($0) })) {
                Text("Newest First".localized).tag(SortOrder.descending)
                Text("Oldest First".localized).tag(SortOrder.ascending)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private func categoryButton(_ category: PacketFilterCategory) -> some View {
        let count = viewModelWrapper.categoryCounts[category, default: 0]
        return FilterButton(
            title: category.localizedName, count: count,
            isSelected: viewModelWrapper.selectedCategory == category,
            tint: category == .errors ? .statusRed : .snagAccent) {
            viewModelWrapper.selectedCategory = category
            viewModelWrapper.updateFilters()
        }
    }
}

struct SecretsButton: View {
    @ObservedObject private var secrets = SecretVisibility.shared

    var body: some View {
        ToolbarIconButton(
            title: secrets.isRevealed ? "Hide Secrets (⇧⌘E)".localized : "Show Secrets (⇧⌘E)".localized,
            icon: secrets.isRevealed ? "eye.slash" : "eye", isOn: secrets.isRevealed) {
            secrets.isRevealed.toggle()
        }
    }
}
