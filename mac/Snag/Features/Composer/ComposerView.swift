import SwiftUI

struct ComposerView: View {
    @ObservedObject var composer: ComposerController = ComposerController.shared
    @ObservedObject var store: RequestDraftStore = RequestDraftStore.shared
    @State private var showImport: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            ComposerTabStrip()
            Divider()

            if let draft = composer.activeDraft {
                DraftEditorView(draft: draft)
                    .id(draft.id)
            } else {
                emptyState
            }
        }
        .sheet(isPresented: $showImport) {
            ImportRequestSheet(isPresented: $showImport)
        }
    }

    private var emptyState: some View {
        EmptyMessage(
            icon: "square.and.pencil", title: "No draft selected".localized,
            detail: "Right-click a captured request and choose 'Edit & Resend', or click + above.".localized) {
            HStack {
                Button("New Draft".localized) { _ = composer.newBlankDraft() }
                Button("Paste cURL…".localized) { showImport = true }
            }
        }
    }
}
