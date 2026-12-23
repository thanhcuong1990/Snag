import SwiftUI

struct SidebarDeviceRow: View {
    let device: SnagDeviceController
    let project: SnagProjectController
    let isSelected: Bool
    @StateObject private var updates: DeviceUpdates

    init(device: SnagDeviceController, project: SnagProjectController, isSelected: Bool) {
        self.device = device
        self.project = project
        self.isSelected = isSelected
        _updates = StateObject(wrappedValue: DeviceUpdates([device]))
    }

    var body: some View {
        TimelineView(.everyMinute) { _ in
            SidebarRowButton(isSelected: isSelected, indent: 12) {
                SnagController.shared.open(device, in: project)
            } content: {
                row
            }
            .help(tooltip)
            .accessibilityLabel(accessibilityText)
            .contextMenu { menu }
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(device.isConnected ? Color(nsColor: ThemeColor.statusGreenColor) : .clear)
                .overlay(Circle().strokeBorder(device.isConnected ? .clear : secondaryColor, lineWidth: 1))
                .frame(width: 7, height: 7)

            Image(systemName: device.iconName)
                .font(.snag(.body, .light))
                .frame(width: 16)
                .foregroundStyle(isSelected ? Color.white : Color.secondaryLabelColor)

            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.snag(.body))
                    .foregroundStyle(isSelected ? Color.white : (device.isConnected ? Color.labelColor : Color.secondaryLabelColor))
                Text(detail)
                    .font(.snag(.label))
                    .foregroundStyle(secondaryColor)
            }
            .lineLimit(1)
            .truncationMode(.tail)

            Spacer(minLength: 4)

            SidebarCounts(requests: device.packets.count, failures: device.unseenFailures.count, isSelected: isSelected)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button("Compare Runs…".localized) { RunComparisonController.shared.open(with: device) }
            .disabled(device.packets.isEmpty)
        Button("Insights…".localized) { InsightsController.shared.open(.check, device: device) }
            .disabled(device.packets.isEmpty)
        Button("Test Conditions…".localized) { SimulationController.shared.open(.badDay, device: device) }
        Button("Clear Requests and Logs".localized) { device.clear() }
            .disabled(device.packets.isEmpty && device.logs.isEmpty)
        Divider()
        if let ipAddress = device.ipAddress {
            Button("Copy IP Address".localized) { Pasteboard.copy(ipAddress) }
        }
        if let bundleId = project.bundleId {
            Button("Copy Bundle ID".localized) { Pasteboard.copy(bundleId) }
        }
        Divider()
        Button("Remove Device and Its Requests".localized, role: .destructive) {
            SnagController.shared.remove(device, from: project)
        }
        .disabled(device.isConnected)
    }

    private var name: String { device.deviceName ?? "Unknown Device".localized }

    private var secondaryColor: Color {
        isSelected ? Color.white.opacity(0.8) : Color.secondaryLabelColor
    }

    private var detail: String {
        guard device.isConnected else { return device.disconnectionText(now: Date()) }
        return [device.systemText, LocalMachine.label(for: device.hostMachine)].compactMap(\.self).joined(separator: ", ")
    }

    private var tooltip: String {
        [name, device.systemText, LocalMachine.label(for: device.hostMachine), device.ipAddress,
         device.isConnected ? "Connected".localized : device.disconnectionText(now: Date())]
            .compactMap(\.self).joined(separator: "\n")
    }

    private var accessibilityText: String {
        var parts = [name, device.isConnected ? "Connected".localized : device.disconnectionText(now: Date()),
                     device.packets.count == 1 ? "1 request".localized : "%lld requests".localized(with: device.packets.count)]
        if !device.unseenFailures.isEmpty {
            parts.append(device.unseenFailures.count == 1
                ? "1 new failure".localized : "%lld new failures".localized(with: device.unseenFailures.count))
        }
        return parts.joined(separator: ", ")
    }
}

extension SnagDeviceController {

    func disconnectionText(now: Date) -> String {
        guard let disconnectedAt else { return "Not connected".localized }
        guard now.timeIntervalSince(disconnectedAt) >= 60 else { return "Disconnected just now".localized }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return "Disconnected %@".localized(with: formatter.localizedString(for: disconnectedAt, relativeTo: now))
    }

    var iconName: String {
        let text = [deviceName, deviceDescription].compactMap(\.self).joined(separator: " ").lowercased()
        if text.contains("ipad") { return "ipad" }
        if text.contains("iphone") || text.contains("ios") { return "iphone" }
        if text.contains("android") { return "smartphone" }
        if text.contains("mac") || text.contains("x86_64") || text.contains("arm64") { return "laptopcomputer" }
        return "desktopcomputer"
    }

    /// The system and its version, such as "iOS 27.3".
    var systemText: String? {
        guard let deviceDescription, !deviceDescription.isEmpty else { return nil }
        guard let range = deviceDescription.range(of: "\\d+(\\.\\d+)?", options: .regularExpression) else {
            return deviceDescription
        }
        let version = String(deviceDescription[range])
        let system = ["macOS", "iOS", "Android"].first { deviceDescription.localizedCaseInsensitiveContains($0) }
        return system.map { "\($0) \(version)" } ?? version
    }
}
