import SwiftUI

struct RequestBar: View {
    @ObservedObject var draft: RequestDraft
    @ObservedObject var sender: RequestSender = RequestSender.shared
    let onSend: () -> Void

    private static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    var body: some View {
        HStack(spacing: 8) {
            methodMenu

            TextField("https://api.example.com/path".localized, text: urlBinding)
            .onSubmit { if canSend { onSend() } }
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12).monospaced())

            if draft.data.isModifiedFromOrigin {
                Button(action: revert) {
                    Image(systemName: "arrow.uturn.backward")
                }
                .help("Revert to the captured request".localized)
            }

            if sender.isSending(draftId: draft.id) {
                Button(action: { sender.cancel(draft.id) }) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).scaleEffect(0.7)
                        Text("Cancel".localized)
                    }
                    .frame(minWidth: 72)
                }
                .keyboardShortcut(".", modifiers: [.command])
            } else {
                Button(action: onSend) {
                    Label("Send".localized, systemImage: "paperplane.fill")
                        .frame(minWidth: 72)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(!canSend)
                .help("Send (⌘↩)".localized)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var canSend: Bool {
        !draft.data.url.trimmingCharacters(in: .whitespaces).isEmpty && !sender.isSending(draftId: draft.id)
    }

    private var methodMenu: some View {
        Menu {
            ForEach(menuMethods, id: \.self) { m in
                Button(m) { setMethod(m) }
            }
        } label: {
            Text(draft.data.method.uppercased())
                .font(.system(size: 12, weight: .bold).monospaced())
                .foregroundStyle(Self.color(for: draft.data.method))
        }
        .menuStyle(.borderlessButton)
        .frame(width: 92)
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
    }

    /// Keeps an unusual captured method (PROPFIND, PURGE…) selectable after switching away.
    private var menuMethods: [String] {
        var list = Self.methods
        if let origin = draft.data.origin?.method.uppercased(), !list.contains(origin) { list.append(origin) }
        let current = draft.data.method.uppercased()
        if !list.contains(current) { list.append(current) }
        return list
    }

    static func color(for method: String) -> Color {
        switch method.uppercased() {
        case "GET":    return .methodGet
        case "POST":   return .methodPost
        case "PUT":    return .methodPut
        case "PATCH":  return .methodPatch
        case "DELETE": return .methodDelete
        default:       return .secondary
        }
    }

    private func setMethod(_ m: String) {
        draft.data.method = m
        RequestDraftStore.shared.scheduleSave(draft)
    }

    private func revert() {
        draft.data.revertToOrigin()
        RequestDraftStore.shared.scheduleSave(draft)
    }

    private var urlBinding: Binding<String> {
        Binding(
            get: { draft.data.url },
            set: {
                draft.data.url = $0
                draft.data.queryParams = RequestDraftData.parseQueryItems(from: $0)
                RequestDraftStore.shared.scheduleSave(draft)
            }
        )
    }
}
