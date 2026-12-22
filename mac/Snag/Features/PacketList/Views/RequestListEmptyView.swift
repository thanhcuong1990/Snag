import SwiftUI

struct RequestListEmptyView: View {
    @ObservedObject var viewModelWrapper: PacketsViewModelWrapper
    @ObservedObject private var controller = SnagController.shared

    var body: some View {
        if viewModelWrapper.totalCount > 0 {
            EmptyMessage(icon: "line.3.horizontal.decrease", title: "No matching requests".localized) {
                Button("Clear Filters".localized, action: viewModelWrapper.clearFilters)
            }
        } else if controller.route == .saved {
            EmptyMessage(icon: "folder", title: "No saved requests".localized,
                         detail: "Right-click a request and choose Save Request to keep it here.".localized)
        } else if let device = controller.selectedProjectController?.selectedDeviceController {
            WaitingForDeviceView(device: device, what: "No requests yet".localized,
                                 detail: "Requests appear here as the app makes them.".localized)
        } else {
            SetupGuideView()
        }
    }
}

struct WaitingForDeviceView: View {
    @ObservedObject var device: SnagDeviceController
    let what: String
    let detail: String

    var body: some View {
        EmptyMessage(
            icon: "antenna.radiowaves.left.and.right", title: what,
            detail: device.isConnected ? detail : "This app is not connected. Open it on the device to continue.".localized)
    }
}

/// What to do before the first app connects.
struct SetupGuideView: View {
    private static let repository = "https://github.com/thanhcuong1990/Snag"
    private static let androidLibrary = "io.github.thanhcuong1990:snag"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Connect your first app".localized)
                    .font(.snag(.title, .semibold))
                    .foregroundStyle(Color.labelColor)
                    .accessibilityAddTraits(.isHeader)
                step(1, "Add Snag to the app".localized) {
                    CopyRow(label: "iOS", value: Self.repository, guide: Self.repository + "#-ios-integration")
                    CopyRow(label: "Android", value: Self.androidLibrary, guide: Self.repository + "#-android-integration")
                }
                step(2, "Run a debug build".localized) {
                    Text("Snag starts with the app. Nothing to call.".localized)
                }
                step(3, "Put the device on the same Wi-Fi as this Mac".localized) {
                    Text("Simulators and emulators on this Mac connect by themselves. On an iPhone, allow local network access when asked.".localized)
                }
            }
            .font(.snag(.label))
            .foregroundStyle(Color.secondaryLabelColor)
            .frame(maxWidth: 440, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
    }

    private func step(_ number: Int, _ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.snag(.label, .semibold))
                .foregroundStyle(Color.snagAccent)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.snagAccent.opacity(0.16)))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.snag(.body, .medium)).foregroundStyle(Color.labelColor)
                content().fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct CopyRow: View {
    let label: String
    let value: String
    let guide: String

    var body: some View {
        HStack(spacing: 8) {
            Text(label).frame(width: 48, alignment: .leading)
            Text(value).monospaced().textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            ToolbarIconButton(title: "Copy".localized, icon: "doc.on.doc") { Pasteboard.copy(value) }
            if let url = URL(string: guide) {
                Link("Guide".localized, destination: url).foregroundStyle(Color.snagAccent)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(Color.secondaryLabelColor.opacity(0.08)))
    }
}
