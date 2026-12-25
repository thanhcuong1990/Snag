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
                    viewModelWrapper: viewModelWrapper, isAddressFilterFocused: $isAddressFilterFocused)
                let columns = PacketColumns(width: geometry.size.width)
                if !viewModelWrapper.items.isEmpty { PacketsColumnHeaders(columns: columns) }
                packetList(columns: columns)
            }
        }
        .tint(.snagAccent)
        .onReceive(NotificationCenter.default.publisher(for: .focusPacketSearch)) { _ in
            isAddressFilterFocused = true
        }
    }

    // MARK: - Subviews

    private func packetList(columns: PacketColumns) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(viewModelWrapper.items, id: \.id) { item in
                        row(item, columns: columns).id(item.id)
                    }
                }
            }
            .overlay {
                if viewModelWrapper.items.isEmpty { RequestListEmptyView(viewModelWrapper: viewModelWrapper) }
            }
            .background(Color.packetListAndDetailBackgroundColor)
            .onReceive(NotificationCenter.default.publisher(for: .navigatePacketUp)) { _ in
                navigate(offset: -1, proxy: proxy)
            }
            .onReceive(NotificationCenter.default.publisher(for: .navigatePacketDown)) { _ in
                navigate(offset: +1, proxy: proxy)
            }
            .onReceive(NotificationCenter.default.publisher(for: .revealPacket)) { _ in
                scrollToRevealedPacket(proxy: proxy)
            }
            // The rows of another device arrive after the request to reveal one of them.
            .onChange(of: rowToReveal, initial: true) {
                scrollToRevealedPacket(proxy: proxy)
            }
        }
    }

    private func row(_ item: SnagPacket, columns: PacketColumns) -> some View {
        PacketRowView(
            packet: item,
            isSelected: viewModelWrapper.selectedPacket === item,
            bar: viewModelWrapper.timeline.bars[item.id],
            columns: columns
        )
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
        .accessibilityAction { onPacketSelect(item) }
        .onRightClick {
            SidebarFocus.shared.isActive = false
            onPacketSelect(item)
        }
        .contextMenu { RequestActions(packet: item) }
    }

    /// The request to reveal, once the list has a row for it.
    private var rowToReveal: String? {
        guard let id = SnagController.shared.packetIdToReveal,
              viewModelWrapper.items.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    private func scrollToRevealedPacket(proxy: ScrollViewProxy) {
        guard let id = rowToReveal else { return }
        SnagController.shared.packetIdToReveal = nil
        proxy.scrollTo(id, anchor: .center)
    }

    private func navigate(offset: Int, proxy: ScrollViewProxy) {
        guard let next = viewModelWrapper.adjacentPacket(offset: offset) else { return }
        onPacketSelect(next)
        proxy.scrollTo(next.id)
    }
}
