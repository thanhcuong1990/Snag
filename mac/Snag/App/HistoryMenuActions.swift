import Cocoa

/// Menu commands for keeping captured requests across restarts.
@MainActor
final class HistoryMenuActions: NSObject, NSMenuItemValidation {

    static let shared = HistoryMenuActions()

    func addItems(to menu: NSMenu) {
        menu.addItem(item("Keep Traffic After Quit".localized, #selector(toggle(_:))))

        let ages = NSMenu(title: "Keep Traffic For".localized)
        for days in TrafficHistory.dayChoices {
            let title = days == 1 ? "1 Day".localized : "%d Days".localized(with: days)
            let choice = item(title, #selector(chooseDays(_:)))
            choice.tag = days
            ages.addItem(choice)
        }
        let agesItem = NSMenuItem(title: ages.title, action: nil, keyEquivalent: "")
        agesItem.submenu = ages
        menu.addItem(agesItem)

        menu.addItem(item("Clear All Traffic…".localized, #selector(clearAll(_:))))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func toggle(_ sender: Any?) {
        let history = TrafficHistory.shared
        if history.isOn {
            guard confirm(
                "Stop keeping traffic?".localized,
                "Snag deletes the requests it stored on this Mac. Requests in the window stay until you quit.".localized,
                button: "Stop and Delete".localized) else { return }
            Task {
                do { try await history.turnOff() } catch { show(error) }
            }
        } else {
            guard confirm(
                "Keep traffic after Snag quits?".localized,
                "Snag stores captured requests on this Mac as they were sent, including tokens, passwords and cookies. Only your user account can read the file, it is left out of backups, and requests older than the chosen age are deleted.".localized,
                button: "Keep Traffic".localized) else { return }
            Task {
                await history.turnOn()
                if let problem = history.problem { show(SQLiteError(message: problem)) }
            }
        }
    }

    @objc private func chooseDays(_ sender: NSMenuItem) {
        let days = sender.tag
        Task { await TrafficHistory.shared.setDays(days) }
    }

    @objc private func clearAll(_ sender: Any?) {
        guard confirm(
            "Clear all traffic?".localized,
            "This deletes the requests and logs of every app and device, including those stored on this Mac. Saved requests and drafts stay. You can’t undo this.".localized,
            button: "Clear All".localized) else { return }
        Task {
            do { try await SnagController.shared.clearAllTraffic() } catch { show(error) }
        }
    }

    private func confirm(_ title: String, _ text: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel".localized)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func show(_ error: any Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "The stored traffic could not be changed".localized
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let history = TrafficHistory.shared
        switch menuItem.action {
        case #selector(toggle(_:)):
            menuItem.state = history.isOn ? .on : .off
            menuItem.toolTip = history.problem
            menuItem.title = history.isOn && history.problem != nil
                ? "Keep Traffic After Quit (not working)".localized
                : "Keep Traffic After Quit".localized
            return true
        case #selector(chooseDays(_:)):
            menuItem.state = menuItem.tag == history.days ? .on : .off
            return history.isOn
        default:
            return true
        }
    }
}
