import SwiftUI

/// All requests of one video as one row. A click shows them.
struct StreamRowView: View {
    let group: StreamGroup
    let isExpanded: Bool
    let columns: PacketColumns
    @ObservedObject private var secrets = SecretVisibility.shared
    @State private var isHovered = false

    private var failures: Int { group.failureCount(now: Date()) }

    var body: some View {
        let failures = failures
        HStack(spacing: PacketColumns.spacing) {
            Image(systemName: "chevron.right")
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: PacketColumns.status, alignment: .leading)
                .accessibilityHidden(true)
            Text("Media".localized)
                .font(.snag(.label))
                .frame(width: PacketColumns.method, alignment: .leading)
            name(failures: failures)
            if columns.showsSize {
                Text(size).frame(width: PacketColumns.size, alignment: .trailing)
            }
            if columns.showsTime {
                Text(time).frame(width: PacketColumns.time, alignment: .trailing)
            }
        }
        .font(.snag(.label).monospacedDigit())
        .foregroundStyle(Color.secondaryLabelColor)
        .lineLimit(1)
        .padding(.horizontal, PacketColumns.horizontalPadding)
        .frame(height: PacketRowView.height)
        .background(fill(hasFailures: failures > 0))
        .overlay(alignment: .bottom) { Color.separator.opacity(0.7).frame(height: 1) }
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue((isExpanded ? "Expanded" : "Collapsed").localized)
    }

    private func name(failures: Int) -> some View {
        let title = RequestTitle(url: secrets.url(group.id) ?? "")
        let parts = [title.host, "%d requests".localized(with: group.packets.count),
                     columns.showsSize || group.bytes == 0 ? "" : size,
                     failures > 0 ? "%d failed".localized(with: failures) : ""]
        return VStack(alignment: .leading, spacing: 1) {
            Text(title.name)
                .font(.snag(.body, .medium))
                .foregroundStyle(Color.labelColor)
                .truncationMode(.middle)
            Text(parts.filter { !$0.isEmpty }.joined(separator: ", "))
                .foregroundStyle(failures > 0 ? Color.statusRed : Color.secondaryLabelColor)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(secrets.url(group.id) ?? "")
    }

    private var size: String {
        let bytes = group.bytes
        return bytes > 0 ? OverviewRepresentation.formatBytes(bytes) : "–"
    }

    private var time: String {
        group.packets.first?.requestInfo?.startDate.map(PacketRowView.timeFormatter.string) ?? ""
    }

    private func fill(hasFailures: Bool) -> Color {
        if hasFailures { return .statusRed.opacity(isHovered ? 0.14 : 0.08) }
        return isHovered ? .secondaryLabelColor.opacity(0.08) : .clear
    }
}
