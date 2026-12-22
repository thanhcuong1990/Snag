import SwiftUI

/// Saved requests and drafts.
struct SidebarRequestsSection: View {
    @ObservedObject private var store = RequestDraftStore.shared
    @ObservedObject private var saved = SavedPacketStore.shared
    @ObservedObject private var composer = ComposerController.shared
    @ObservedObject private var snagController = SnagController.shared
    @ObservedObject private var settings = SettingsManager.shared

    private var isCollapsed: Bool { settings.collapsedSidebarItems.contains(SidebarRows.draftsKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                SidebarSectionTitle(title: "Requests".localized)
                Spacer()
                Button {
                    _ = composer.newBlankDraft()
                    snagController.selectCompose()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.secondaryLabelColor)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("New Draft".localized)
                .accessibilityLabel("New Draft".localized)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 2)

            SidebarRowButton(isSelected: savedSelected) {
                snagController.selectSaved()
            } content: {
                label("Saved Requests".localized, icon: "folder", count: saved.savedPackets.count, isSelected: savedSelected)
            }

            SidebarRowButton(isSelected: false) {
                settings.toggleSidebarItem(SidebarRows.draftsKey)
            } content: {
                HStack(spacing: 8) {
                    label("Drafts".localized, icon: "square.and.pencil", count: store.drafts.count, isSelected: false)
                    if !store.drafts.isEmpty { SidebarChevron(isCollapsed: isCollapsed) }
                }
            }
            .help("Requests you edited in the Composer".localized)
            .accessibilityValue(isCollapsed ? "Collapsed".localized : "Expanded".localized)

            if !isCollapsed {
                ForEach(store.drafts) { DraftSidebarRow(draft: $0) }
            }
        }
    }

    private var savedSelected: Bool { snagController.route == .saved }

    private func label(_ title: String, icon: String, count: Int, isSelected: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .light))
                .frame(width: 16)
                .foregroundStyle(isSelected ? Color.white : Color.secondaryLabelColor)
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(isSelected ? Color.white : Color.labelColor)
                .lineLimit(1)
            Spacer(minLength: 4)
            SidebarCounts(requests: count, failures: 0, isSelected: isSelected)
        }
    }
}

struct DraftSidebarRow: View {
    @ObservedObject var draft: RequestDraft
    @ObservedObject var composer: ComposerController = ComposerController.shared
    @ObservedObject var snagController: SnagController = SnagController.shared

    private var isSelected: Bool {
        snagController.route == .compose && composer.activeDraftId == draft.id
    }

    var body: some View {
        SidebarRowButton(isSelected: isSelected, indent: 24) {
            snagController.open(.draft(draft))
        } content: {
            HStack(spacing: 6) {
                Text(draft.data.method.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : methodColor(for: draft.data.method))
                Text(draft.data.title + (draft.isDirty ? " *" : ""))
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(isSelected ? Color.white : Color.labelColor)
            }
        }
        .help(draft.data.url)
        .contextMenu {
            Button("Rename".localized) {
                renameDraft()
            }
            Button("Duplicate".localized) {
                _ = RequestDraftStore.shared.duplicate(draft)
            }
            Divider()
            Button("Delete".localized, role: .destructive) {
                composer.delete(draft)
            }
        }
    }

    private func renameDraft() {
        let alert = NSAlert()
        alert.messageText = "Rename Draft".localized
        alert.informativeText = "Choose a name for this draft.".localized
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK".localized)
        alert.addButton(withTitle: "Cancel".localized)

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 22))
        textField.stringValue = draft.data.name
        textField.placeholderString = draft.data.displayName
        alert.accessoryView = textField

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }
        draft.data.name = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        RequestDraftStore.shared.scheduleSave(draft)
    }

    private func methodColor(for method: String) -> Color {
        switch method.uppercased() {
        case "GET":    return .methodGet
        case "POST":   return .methodPost
        case "PUT":    return .methodPut
        case "PATCH":  return .methodPatch
        case "DELETE": return .methodDelete
        default:       return .secondaryLabelColor
        }
    }
}
