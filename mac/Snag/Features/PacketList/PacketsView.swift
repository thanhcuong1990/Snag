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
                    ForEach(viewModelWrapper.rows) { row in
                        switch row {
                        case .request(let item, let isInStream):
                            self.row(item, columns: columns, isInStream: isInStream).id(item.id)
                        case .stream(let group, let isExpanded):
                            streamRow(group, isExpanded: isExpanded, columns: columns)
                        }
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

    private func streamRow(_ group: StreamGroup, isExpanded: Bool, columns: PacketColumns) -> some View {
        StreamRowView(group: group, isExpanded: isExpanded, columns: columns)
            .contentShape(Rectangle())
            .onTapGesture {
                SidebarFocus.shared.isActive = false
                isAddressFilterFocused = false
                viewModelWrapper.toggle(group)
            }
            .accessibilityAction { viewModelWrapper.toggle(group) }
    }

    private func row(_ item: SnagPacket, columns: PacketColumns, isInStream: Bool) -> some View {
        PacketRowView(
            packet: item,
            isSelected: viewModelWrapper.selectedPacket === item,
            bar: viewModelWrapper.timeline.bars[item.id],
            columns: columns,
            isInStream: isInStream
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
        guard let id = rowToReveal, let packet = viewModelWrapper.items.first(where: { $0.id == id }) else { return }
        SnagController.shared.packetIdToReveal = nil
        viewModelWrapper.uncover(packet)
        // The list has the row only after its next update.
        DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
    }

    private func navigate(offset: Int, proxy: ScrollViewProxy) {
        guard let next = viewModelWrapper.adjacentPacket(offset: offset) else { return }
        onPacketSelect(next)
        proxy.scrollTo(next.id)
    }
}
