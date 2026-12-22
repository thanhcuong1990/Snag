import Combine
import SwiftUI

struct SidebarProjectHeader: View {
    @ObservedObject var project: SnagProjectController
    let devices: [SnagDeviceController]
    let isCollapsed: Bool
    /// The open device is folded away under this header.
    let holdsSelection: Bool
    let onToggle: () -> Void

    var body: some View {
        SidebarRowButton(isSelected: holdsSelection, action: onToggle) {
            HStack(spacing: 8) {
                SidebarChevron(isCollapsed: isCollapsed)
                icon
                Text(project.projectName ?? "Unknown Project".localized)
                    .font(.snag(.body, .semibold))
                    .foregroundStyle(holdsSelection ? Color.white : Color.labelColor)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isCollapsed {
                    SidebarAppCounts(devices: devices, isSelected: holdsSelection)
                }
            }
        }
        .help(project.bundleId ?? "")
        .accessibilityLabel(project.projectName ?? "Unknown Project".localized)
        .accessibilityValue(isCollapsed ? "Collapsed".localized : "Expanded".localized)
        .contextMenu {
            Button(isCollapsed ? "Expand".localized : "Collapse".localized, action: onToggle)
            if let bundleId = project.bundleId {
                Button("Copy Bundle ID".localized) { Pasteboard.copy(bundleId) }
            }
            Divider()
            Button("Clear Requests and Logs".localized) {
                project.deviceControllers.forEach { $0.clear() }
            }
            Button("Remove Disconnected Devices and Their Requests".localized, role: .destructive) {
                project.deviceControllers.filter { !$0.isConnected }.forEach {
                    SnagController.shared.remove($0, from: project)
                }
            }
            .disabled(project.deviceControllers.allSatisfy(\.isConnected))
        }
    }

    private var icon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.control)
                .fill(Color.secondaryLabelColor.opacity(0.1))
            if let iconImage {
                Image(nsImage: iconImage)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Radius.control))
            } else {
                Text(project.projectName?.prefix(1).uppercased() ?? "")
                    .font(.snag(.label, .semibold))
                    .foregroundStyle(holdsSelection ? Color.white : Color.labelColor)
            }
        }
        .frame(width: 22, height: 22)
    }

    private var iconImage: NSImage? {
        guard let appIcon = project.appIcon,
              let data = Data(base64Encoded: appIcon, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return NSImage(data: data)
    }
}

/// The counts of every device of a folded app, refreshed as traffic arrives.
private struct SidebarAppCounts: View {
    let devices: [SnagDeviceController]
    let isSelected: Bool
    @State private var refresh = 0

    var body: some View {
        SidebarCounts(
            requests: devices.reduce(0) { $0 + $1.packets.count },
            failures: devices.reduce(0) { $0 + $1.unseenFailures.count },
            isSelected: isSelected
        )
        .id(refresh)
        .onReceive(
            Publishers.MergeMany(devices.map(\.objectWillChange))
                .throttle(for: .milliseconds(250), scheduler: DispatchQueue.main, latest: true)
                .receive(on: DispatchQueue.main)
        ) { _ in refresh += 1 }
    }
}
