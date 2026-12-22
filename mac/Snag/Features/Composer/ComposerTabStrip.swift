import SwiftUI

struct ComposerTabStrip: View {
    @ObservedObject var composer: ComposerController = ComposerController.shared
    @ObservedObject var store: RequestDraftStore = RequestDraftStore.shared
    @State private var showImport: Bool = false
    @State private var showExport: Bool = false

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(composer.openDraftIds, id: \.self) { id in
                        if let draft = store.draft(withId: id) {
                            ComposerTab(draft: draft, isActive: composer.activeDraftId == id)
                                .onTapGesture { composer.activate(id) }
                        }
                    }

                    Button(action: { _ = composer.newBlankDraft() }) {
                        Image(systemName: "plus")
                            .font(.snag(.label, .medium))
                            .foregroundStyle(Color.secondaryLabelColor)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .help("New Draft".localized)
                }
                .padding(.horizontal, 4)
                .padding(.top, 4)
            }
            .layoutPriority(1)

            Divider()
                .frame(height: 18)
                .padding(.horizontal, 4)

            HStack(spacing: 0) {
                Button(action: { showImport = true }) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.snag(.label, .medium))
                        .foregroundStyle(Color.secondaryLabelColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .help("Import…".localized)

                Button(action: { showExport = true }) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.snag(.label, .medium))
                        .foregroundStyle(Color.secondaryLabelColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .help("Export…".localized)
                .disabled(store.drafts.isEmpty)
            }
            .padding(.trailing, 6)
            .padding(.top, 4)
            .fixedSize()
        }
        .frame(height: 32)
        .background(Color.bar)
        .sheet(isPresented: $showImport) {
            ImportRequestSheet(isPresented: $showImport)
        }
        .sheet(isPresented: $showExport) {
            ExportRequestSheet(isPresented: $showExport)
        }
    }
}

struct ComposerTab: View {
    @ObservedObject var draft: RequestDraft
    let isActive: Bool
    @ObservedObject var composer: ComposerController = ComposerController.shared

    var body: some View {
        HStack(spacing: 6) {
            Text(draft.data.method.uppercased())
                .font(.snag(.caption, .semibold))
                .foregroundStyle(Color.method(draft.data.method))
            Text(draft.data.title + (draft.isDirty ? " *" : ""))
                .font(.snag(.label))
                .lineLimit(1)
                .foregroundStyle(isActive ? Color.labelColor : Color.secondaryLabelColor)
            Button(action: { composer.close(draft.id) }) {
                Image(systemName: "xmark")
                    .font(.snag(.caption, .semibold))
                    .foregroundStyle(Color.secondaryLabelColor)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: Radius.control)
                .fill(isActive ? Color.snagAccent.opacity(0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.control)
                .stroke(Color.separator, lineWidth: isActive ? 0 : 0.5)
        )
        .padding(.horizontal, 2)
        .contentShape(Rectangle())
    }
}
