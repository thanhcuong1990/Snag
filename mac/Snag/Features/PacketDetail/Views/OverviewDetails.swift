import SwiftUI

/// Where the request went and where it came from. Each value can be copied.
struct OverviewDetails: View {
    let packet: SnagPacket
    let info: SnagRequestInfo
    @ObservedObject private var secrets = SecretVisibility.shared

    private struct Row {
        let label: String
        let shown: String
        /// The value as captured, which Copy uses.
        let captured: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OverviewSectionTitle(title: "Details".localized)
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                OverviewDetailRow(label: row.label, shown: row.shown, captured: row.captured)
            }
        }
        .padding(.vertical, 12)
    }

    private var rows: [Row] {
        var rows: [Row] = []
        func add(_ label: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            rows.append(Row(label: label, shown: value, captured: value))
        }

        if let url = info.url {
            if let parts = URLComponents(string: url), let host = parts.host {
                add("Host".localized, parts.port.map { "\(host):\($0)" } ?? host)
                add("Path".localized, parts.path.isEmpty ? "/" : parts.path)
                for (index, item) in (parts.queryItems ?? []).enumerated() {
                    let value = item.value ?? ""
                    let isHidden = !secrets.isRevealed && secrets.rules.isSecret(item.name)
                    rows.append(Row(
                        label: index == 0 ? "Query".localized : "",
                        shown: "\(item.name)=\(isHidden ? SecretMasking.maskValue(value) : value)",
                        captured: value))
                }
            } else {
                rows.append(Row(label: "URL".localized, shown: secrets.url(url) ?? url, captured: url))
            }
        }
        add("Started".localized, packet.startedAt.formatted(
            .dateTime.year().month().day().hour().minute().second().secondFraction(.fractional(3))))
        add("App".localized, packet.project?.projectName)
        add("Device".localized, [packet.device?.deviceName, packet.device?.deviceDescription]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        return rows
    }
}

private struct OverviewDetailRow: View {
    let label: String
    let shown: String
    let captured: String
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(Color.secondary)
                .frame(width: 56, alignment: .leading)
            Text(shown)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button { Pasteboard.copy(captured) } label: {
                Image(systemName: "doc.on.doc")
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .opacity(isHovered ? 1 : 0)
            .help("Copy Value".localized)
            .accessibilityLabel("Copy Value".localized)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .background(isHovered ? Color.primary.opacity(0.05) : Color.clear)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Copy Value".localized) { Pasteboard.copy(captured) }
        }
    }
}
