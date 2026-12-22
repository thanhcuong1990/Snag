import Foundation

/// Whether the arrow keys belong to the sidebar or to the request list.
@MainActor
final class SidebarFocus: ObservableObject {
    static let shared = SidebarFocus()

    @Published var isActive = false
}

/// A sidebar row the arrow keys can stop on.
@MainActor
enum SidebarRow {
    /// A folded app stands for its selected device.
    case device(SnagDeviceController, in: SnagProjectController)
    case saved
    case draft(RequestDraft)

    func matches(_ other: SidebarRow) -> Bool {
        switch (self, other) {
        case (.device(let lhs, _), .device(let rhs, _)): lhs === rhs
        case (.saved, .saved): true
        case (.draft(let lhs), .draft(let rhs)): lhs === rhs
        default: false
        }
    }
}

/// The rows on show, from top to bottom.
@MainActor
struct SidebarRows {
    static let draftsKey = "section.drafts"

    let rows: [SidebarRow]

    init(projects: [SnagProjectController], drafts: [RequestDraft], collapsed: Set<String>, onlyLocal: Bool) {
        var rows: [SidebarRow] = []
        for project in projects {
            let devices = project.visibleDevices(onlyLocal: onlyLocal)
            if collapsed.contains(project.sidebarKey) {
                let selected = devices.first { $0 === project.selectedDeviceController }
                if let device = selected ?? devices.first { rows.append(.device(device, in: project)) }
            } else {
                rows += devices.map { .device($0, in: project) }
            }
        }
        rows.append(.saved)
        if !collapsed.contains(Self.draftsKey) { rows += drafts.map(SidebarRow.draft) }
        self.rows = rows
    }

    /// The row `offset` steps from `current`, or nil at either end. Starts at the top without a current row.
    func row(from current: SidebarRow?, offset: Int) -> SidebarRow? {
        guard let current, let index = rows.firstIndex(where: { $0.matches(current) }) else { return rows.first }
        let target = index + offset
        return rows.indices.contains(target) ? rows[target] : nil
    }
}

extension SnagProjectController {

    /// Identifies the app when remembering that it is folded.
    var sidebarKey: String { "app." + (bundleId ?? projectName ?? "") }

    func visibleDevices(onlyLocal: Bool) -> [SnagDeviceController] {
        guard onlyLocal else { return deviceControllers }
        let local = deviceControllers.filter { !LocalMachine.isRemote($0.hostMachine) }
        return local.isEmpty ? deviceControllers : local
    }
}

extension SnagController {

    var currentSidebarRow: SidebarRow? {
        switch route {
        case .saved:
            return .saved
        case .compose:
            return ComposerController.shared.activeDraft.map(SidebarRow.draft)
        case .network, .logs:
            guard let project = selectedProjectController, let device = project.selectedDeviceController else { return nil }
            return .device(device, in: project)
        }
    }

    func open(_ row: SidebarRow) {
        switch row {
        case .device(let device, let project):
            open(device, in: project)
        case .saved:
            selectSaved()
        case .draft(let draft):
            ComposerController.shared.open(draft)
            selectCompose()
        }
    }
}
