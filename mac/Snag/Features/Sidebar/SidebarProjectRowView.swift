import SwiftUI

struct SidebarProjectRowView: View {
    @ObservedObject var project: SnagProjectController
    @ObservedObject var snagController: SnagController = SnagController.shared
    @ObservedObject var settings: SettingsManager = SettingsManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            SidebarProjectHeader(
                project: project,
                devices: devices,
                isCollapsed: isCollapsed,
                holdsSelection: isCollapsed && devices.contains { isSelected($0) },
                onToggle: { settings.toggleSidebarItem(project.sidebarKey) }
            )
            if !isCollapsed {
                ForEach(devices, id: \.self) { device in
                    SidebarDeviceRow(device: device, project: project, isSelected: isSelected(device))
                }
            }
        }
    }

    private var isCollapsed: Bool { settings.collapsedSidebarItems.contains(project.sidebarKey) }

    private var devices: [SnagDeviceController] {
        project.visibleDevices(onlyLocal: settings.showOnlyLocalDevices)
    }

    private func isSelected(_ device: SnagDeviceController) -> Bool {
        (snagController.route == .network || snagController.route == .logs)
            && snagController.selectedProjectController === project
            && project.selectedDeviceController === device
    }
}
