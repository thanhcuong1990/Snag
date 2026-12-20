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
        VStack(spacing: 12) {
            Image(systemName: "rectangle.dashed.and.paperclip")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Color.secondary)
            Text("No draft selected".localized)
                .font(.system(size: 13, weight: .medium))
            Text("Right-click a captured request and choose 'Edit & Resend', or click + above.".localized)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            HStack(spacing: 8) {
                Button("New Draft".localized) {
                    _ = composer.newBlankDraft()
                }
                Button("Paste cURL…".localized) {
                    showImport = true
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
