import SwiftUI

/// Where the request went and where it came from. Each value can be copied.
struct OverviewDetails: View {
    let packet: SnagPacket
    let info: SnagRequestInfo
    @ObservedObject private var secrets = SecretVisibility.shared
    @ObservedObject private var settings = SettingsManager.shared

    private struct Row {
        let label: String
        let shown: String
        /// The value as captured, which Copy uses.
        let captured: String
        /// The page Open Logs opens.
        var logs: URL?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OverviewSectionTitle(title: "Details".localized)
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            let nameWidth = NameColumn.width(for: rows.map(\.label))
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                KeyValueRow(name: row.label, value: row.shown, copied: row.captured, nameWidth: nameWidth) {
                    if let logs = row.logs {
                        ToolbarIconButton(title: "Open Server Logs".localized, icon: "arrow.up.forward.square") {
                            NSWorkspace.shared.open(logs)
                        }
                    }
                }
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
            } else {
                rows.append(Row(label: "URL".localized, shown: secrets.url(url) ?? url, captured: url))
            }
        }
        if let id = ServerLog.requestId(of: info, rules: secrets.isRevealed ? nil : secrets.rules) {
            rows.append(Row(
                label: "Request ID".localized, shown: id, captured: id,
                logs: ServerLog.url(template: settings.serverLogTemplate, id: id)))
        }
        add("Started".localized, packet.startedAt.formatted(
            .dateTime.year().month().day().hour().minute().second().secondFraction(.fractional(3))))
        add("App".localized, packet.project?.projectName)
        add("Sent By".localized, CallSite.all(info.caller).prefix(6).map(\.title).joined(separator: "\n← "))
        add("Device".localized, [packet.device?.deviceName, packet.device?.deviceDescription]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        return rows
    }
}
