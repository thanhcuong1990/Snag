import SwiftUI

struct SidebarDeviceRow: View {
    @ObservedObject var device: SnagDeviceController
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: deviceIconName(for: device.deviceDescription))
                .font(.system(size: 12, weight: .light))
                .frame(width: 16)
                .foregroundStyle(isSelected ? Color.white : Color.secondaryLabelColor)

            VStack(alignment: .leading, spacing: 0) {
                Text(device.deviceName ?? "Unknown Device".localized)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.white : Color.labelColor)

                if let hostLabel = LocalMachine.label(for: device.hostMachine) {
                    Text(hostLabel)
                        .font(.system(size: 9))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondaryLabelColor.opacity(0.7))
                        .padding(.top, 1)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 0) {
                Text(deviceOSVersion(for: device.deviceDescription))
                    .font(.system(size: 10))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondaryLabelColor.opacity(0.7))

                if let ip = device.ipAddress {
                    Text(ip)
                        .font(.system(size: 9))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.7) : Color.secondaryLabelColor.opacity(0.6))
                        .padding(.top, 2)
                }
            }
            .padding(.trailing, 8)
        }
        .padding(.leading, 4)
        .padding(.trailing, 0)
        .padding(.vertical, 6)
        .background(
            ZStack {
                if isSelected {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(nsColor: ThemeColor.rowSelectedColor))
                }
            }
        )
        .contentShape(Rectangle())
        .onTapGesture {
            selectDevice()
        }
    }

    private func selectDevice() {
        if let project = SnagController.shared.projectControllers.first(where: { $0.deviceControllers.contains(device) }) {
            SnagController.shared.selectProject(project)
            project.selectedDeviceController = device
        }
    }

    private func deviceIconName(for description: String?) -> String {
        let desc = description?.lowercased() ?? ""
        if desc.contains("iphone") || desc.contains("ios") {
            return "iphone"
        } else if desc.contains("android") {
            return "smartphone"
        } else if desc.contains("mac") || desc.contains("macos") || desc.contains("x86_64") || desc.contains("arm64") {
            return "laptopcomputer"
        } else if desc.contains("ipad") {
            return "ipad"
        }
        return "desktopcomputer"
    }

    private func deviceOSVersion(for description: String?) -> String {
        let desc = description ?? ""
        if let range = desc.range(of: "\\d+(\\.\\d+)?", options: .regularExpression) {
            let version = String(desc[range])
            let lowerDesc = desc.lowercased()
            if lowerDesc.contains("ios") {
                return "iOS \(version)"
            } else if lowerDesc.contains("macos") {
                return "macOS \(version)"
            } else if lowerDesc.contains("android") {
                return "Android \(version)"
            }
            return version
        }
        return desc
    }
}
