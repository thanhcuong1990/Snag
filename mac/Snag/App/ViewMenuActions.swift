import Cocoa

/// Menu commands controlling what the sidebar and request details show.
@MainActor
final class ViewMenuActions: NSObject, NSMenuItemValidation {

    static let shared = ViewMenuActions()

    enum Tag: Int {
        case onlyLocalDevices = 8200
        case secrets = 8201
        case detailsPosition = 8202
    }

    @objc func toggleOnlyLocalDevices(_ sender: Any?) {
        SettingsManager.shared.showOnlyLocalDevices.toggle()
    }

    @objc func focusSidebar(_ sender: Any?) {
        SidebarFocus.shared.isActive = true
    }

    @objc func toggleSecrets(_ sender: Any?) {
        SecretVisibility.shared.isRevealed.toggle()
    }

    @objc func toggleDetailsPosition(_ sender: Any?) {
        DetailsPosition.shared.prefersBeside.toggle()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch Tag(rawValue: menuItem.tag) {
        case .onlyLocalDevices:
            menuItem.state = SettingsManager.shared.showOnlyLocalDevices ? .on : .off
            menuItem.title = "Only Devices on This Mac".localized + machineSuffix()
            return true
        case .secrets:
            menuItem.title = SecretVisibility.shared.isRevealed ? "Hide Secrets".localized : "Show Secrets".localized
            return true
        case .detailsPosition:
            menuItem.state = DetailsPosition.shared.prefersBeside ? .on : .off
            return DetailsPosition.shared.hasRoom
        case .none:
            return true
        }
    }

    private func machineSuffix() -> String {
        guard let name = LocalMachine.displayName(LocalMachine.name) else { return "" }
        return " (\(name))"
    }
}
