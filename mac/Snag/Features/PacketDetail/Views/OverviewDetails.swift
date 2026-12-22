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
                KeyValueRow(name: row.label, value: row.shown, copied: row.captured, nameWidth: 56) {}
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
