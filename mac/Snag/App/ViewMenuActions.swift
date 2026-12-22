import Cocoa

/// Menu commands controlling what the sidebar and request details show.
@MainActor
final class ViewMenuActions: NSObject, NSMenuItemValidation {

    static let shared = ViewMenuActions()

    enum Tag: Int {
        case onlyLocalDevices = 8200
        case secrets = 8201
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

    @objc func editSecretNames(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Also hide values named".localized
        alert.informativeText = "Separate names with commas. Snag already hides Authorization, Cookie, and names containing token, secret, password or api key, in headers, query strings, forms and JSON.".localized
        alert.addButton(withTitle: "Save".localized)
        alert.addButton(withTitle: "Cancel".localized)

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = SecretVisibility.shared.extraNames.joined(separator: ", ")
        field.placeholderString = "x-device-id, otp_code"
        alert.accessoryView = field
        alert.layout()
        alert.window.initialFirstResponder = field

        if alert.runModal() == .alertFirstButtonReturn {
            SecretVisibility.shared.setExtraNames(from: field.stringValue)
        }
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
        case .none:
            return true
        }
    }

    private func machineSuffix() -> String {
        guard let name = LocalMachine.displayName(LocalMachine.name) else { return "" }
        return " (\(name))"
    }
}
