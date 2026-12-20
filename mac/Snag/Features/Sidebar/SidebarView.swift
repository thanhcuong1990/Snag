import SwiftUI

struct SidebarView: View {
    @ObservedObject var snagController: SnagController = SnagController.shared
    @ObservedObject var searchViewModel = SearchViewModel.shared
    @ObservedObject var languageManager = LanguageManager.shared
    @Environment(\.colorScheme) var colorScheme

    private var savedSelected: Bool {
        snagController.route == .saved
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Sidebar Title/Header
            Text("REMOTE".localized)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.secondaryLabelColor)
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if snagController.projectControllers.isEmpty {
                        EmptySidebarState()
                    } else {
                        ForEach(snagController.projectControllers, id: \.self) { project in
                            SidebarProjectRowView(project: project)
                        }
                    }
                }
                .padding(.vertical, 8)

                // Saved Requests row
                HStack {
                    Image(systemName: "folder")
                        .font(.system(size: 11))
                    Text("Saved Requests".localized)
                        .font(.system(size: 11, weight: .semibold))
                    Spacer()
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
                .background(savedSelected ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear)
                .foregroundStyle(savedSelected ? Color.white : Color.secondary)
                .onTapGesture {
                    snagController.selectSaved()
                }
                .padding(.top, 8)

                // Composer Section
                DraftSidebarSection()
                    .padding(.top, 8)
            }

            if !searchViewModel.recentSearches.isEmpty {
                Divider()

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("RECENT SEARCHES".localized)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.secondaryLabelColor)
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

            Spacer()
        }
        .background(Color(nsColor: ThemeColor.deviceListBackgroundColor))
    }
}
