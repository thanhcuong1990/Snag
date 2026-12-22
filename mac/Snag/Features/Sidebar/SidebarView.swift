import SwiftUI

struct SidebarView: View {
    @ObservedObject var snagController: SnagController = SnagController.shared
    @ObservedObject var searchViewModel = SearchViewModel.shared
    @ObservedObject var languageManager = LanguageManager.shared
    @Environment(\.colorScheme) var colorScheme

    @ObservedObject private var settings = SettingsManager.shared
    @ObservedObject private var focus = SidebarFocus.shared
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    appsSection
                    Divider().padding(.horizontal, 16)
                    SidebarRequestsSection()
                }
                .padding(.top, 20)
                .padding(.bottom, 12)
            }

            if !searchViewModel.recentSearches.isEmpty {
                Divider()

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        SidebarSectionTitle(title: "Recent Searches".localized)
                        Spacer()
                        Button(action: { searchViewModel.clearAllRecents() }) {
                            Text("Clear".localized)
                                .font(.system(size: 10))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .foregroundStyle(Color.secondaryLabelColor)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(searchViewModel.recentSearches, id: \.self) { search in
                                RecentSearchRow(text: search, action: {
                                    searchViewModel.selectRecentSearch(search)
                                }, deleteAction: {
                                    searchViewModel.deleteRecent(search)
                                })
                            }
                        }
                    }
                    .frame(maxHeight: 100)
                }
                .padding(.bottom, 8)
            }

        }
        .background(Color(nsColor: ThemeColor.deviceListBackgroundColor))
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.downArrow) { move(+1) }
        .onKeyPress(.leftArrow) { fold(true) }
        .onKeyPress(.rightArrow) { fold(false) }
        .onChange(of: focus.isActive) { _, isActive in isFocused = isActive }
        .onChange(of: isFocused) { _, gained in
            // AppKit focuses the first focusable view of a new window, which would take
            // the arrow keys from the request list.
            if gained && !focus.isActive {
                isFocused = false
            } else if !gained {
                focus.isActive = false
            }
        }
    }

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SidebarSectionTitle(title: "Apps".localized)
                Spacer()
                if connectedCount > 0 {
                    Text("%lld connected".localized(with: connectedCount))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryLabelColor)
                }
            }
            .padding(.horizontal, 16)

            if snagController.projectControllers.isEmpty {
                EmptySidebarState()
            } else {
                ForEach(snagController.projectControllers, id: \.self) { project in
                    SidebarProjectRowView(project: project)
                }
            }
        }
    }

    private var connectedCount: Int {
        snagController.projectControllers
            .flatMap { $0.visibleDevices(onlyLocal: settings.showOnlyLocalDevices) }
            .count { $0.isConnected }
    }

    private func move(_ offset: Int) -> KeyPress.Result {
        let rows = SidebarRows(
            projects: snagController.projectControllers,
            drafts: RequestDraftStore.shared.drafts,
            collapsed: settings.collapsedSidebarItems,
            onlyLocal: settings.showOnlyLocalDevices
        )
        if let row = rows.row(from: snagController.currentSidebarRow, offset: offset) {
            snagController.open(row)
        }
        return .handled
    }

    private func fold(_ collapsed: Bool) -> KeyPress.Result {
        let key: String
        switch snagController.currentSidebarRow {
        case .device(_, let project): key = project.sidebarKey
        case .draft: key = SidebarRows.draftsKey
        case .saved, nil: return .ignored
        }
        settings.setSidebarItem(key, collapsed: collapsed)
        return .handled
    }
}
