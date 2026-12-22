import SwiftUI

struct PacketsView: View {
    @ObservedObject var viewModelWrapper: PacketsViewModelWrapper
    @ObservedObject private var comparison = ComparisonController.shared
    @Environment(\.colorScheme) var colorScheme
    var onPacketSelect: (SnagPacket) -> Void

    @FocusState private var isAddressFilterFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                PacketsToolBar(
                    viewModelWrapper: viewModelWrapper, isAddressFilterFocused: $isAddressFilterFocused,
                    width: geometry.size.width)
                packetList(columns: PacketColumns(width: geometry.size.width))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusPacketSearch)) { _ in
            isAddressFilterFocused = true
        }
    }

    // MARK: - Subviews

    private func packetList(columns: PacketColumns) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section(
                        header:
                            VStack(spacing: 0) {
                                PacketsColumnHeaders(viewModelWrapper: viewModelWrapper, columns: columns)
                                Divider()
                            }
                            .background(Color(nsColor: ThemeColor.packetListAndDetailBackgroundColor))
                    ) {
                        ForEach(viewModelWrapper.items, id: \.id) { item in
                            PacketRowView(
                                packet: item,
                                isSelected: viewModelWrapper.selectedPacket === item,
                                isAlternate: item.id.hashValue & 1 != 0,
                                columns: columns
                            )
                            .id(item.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                SidebarFocus.shared.isActive = false
                                isAddressFilterFocused = false
                                if NSEvent.modifierFlags.contains(.command),
                                   let selected = viewModelWrapper.selectedPacket, selected !== item {
                                    comparison.compare(selected, item)
                                } else {
                                    onPacketSelect(item)
                                }
                            }
                            .onRightClick {
                                SidebarFocus.shared.isActive = false
                                onPacketSelect(item)
                            }
                            .contextMenu {
                                Button(NSLocalizedString("Copy cURL", comment: "Copy cURL context menu item")) {
                                    if let curl = item.displayInfo?.toCurlCommand() {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(curl, forType: .string)
                                    }
                                }

                                Button("Copy for AI".localized) {
                                    if let brief = item.brief(now: Date()) { Pasteboard.copy(brief) }
                                }

                                Button("Copy Link".localized) {
                                    Pasteboard.copy(RequestLink.url(for: item.id).absoluteString)
                                }

                                compareItems(for: item)

                                if !viewModelWrapper.isSavedMode {
                                    Button("Mock Response…".localized) { MocksWindowController.shared.mock(item) }
                                }

                                Button("Edit & Resend".localized) {
                                    _ = ComposerController.shared.newDraft(from: item)
                                    SnagController.shared.selectCompose()
                                }

                                Button("Resend".localized) {
                                    let draft = ComposerController.shared.newDraft(from: item)
                                    SnagController.shared.selectCompose()
                                    RequestSender.shared.send(draft)
                                }

                                if viewModelWrapper.isSavedMode {
                                    Button("Delete") {
                                        viewModelWrapper.deletePacket(item)
                                    }
                                } else {
                                    Button("Save Request") {
                                        SavedPacketStore.shared.save(packet: item)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .background(Color(nsColor: ThemeColor.packetListAndDetailBackgroundColor))
            .onReceive(NotificationCenter.default.publisher(for: .navigatePacketUp)) { _ in
                navigate(offset: -1, proxy: proxy)
            }
            .onReceive(NotificationCenter.default.publisher(for: .navigatePacketDown)) { _ in
                navigate(offset: +1, proxy: proxy)
            }
            .onReceive(NotificationCenter.default.publisher(for: .revealPacket)) { notification in
                guard let packet = notification.object as? SnagPacket else { return }
                proxy.scrollTo(packet.id, anchor: .center)
            }
        }
    }

    @ViewBuilder
    private func compareItems(for item: SnagPacket) -> some View {
        if let base = comparison.base, base !== item {
            Button("Compare with “%@”".localized(with: base.shortTitle)) {
                comparison.compare(base, item)
            }
        }
        if comparison.base === item {
            Button("Deselect for Compare".localized) { comparison.base = nil }
        } else {
            Button("Select for Compare".localized) { comparison.base = item }
        }
    }

    private func navigate(offset: Int, proxy: ScrollViewProxy) {
        guard let next = viewModelWrapper.adjacentPacket(offset: offset) else { return }
        onPacketSelect(next)
        proxy.scrollTo(next.id)
    }
}

// MARK: - Extension

extension View {
    @ViewBuilder
    func hideListRowSeparator() -> some View {
        if #available(macOS 13.0, *) {
            self.listRowSeparator(.hidden)
        } else {
            self
        }
    }
}
