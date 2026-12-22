import SwiftUI

struct DraftEditorView: View {
    @ObservedObject var draft: RequestDraft
    @State private var editorTab: EditorTab = .params
    @State private var splitRatio: CGFloat = 0.55
    @State private var isDragging: Bool = false

    enum EditorTab: Hashable { case params, headers, body, code }

    var body: some View {
        VStack(spacing: 0) {
            RequestBar(draft: draft, onSend: send)
            Divider()

            GeometryReader { geo in
                let topHeight = max(120, geo.size.height * splitRatio)
                let bottomHeight = max(120, geo.size.height - topHeight - 1)

                VStack(spacing: 0) {
                    editorPane
                        .frame(height: topHeight)

                    ResizableDivider(isDragging: $isDragging, orientation: .vertical)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    isDragging = true
                                    let total = geo.size.height
                                    guard total > 0 else { return }
                                    let next = (topHeight + value.translation.height) / total
                                    splitRatio = min(0.85, max(0.15, next))
                                }
                                .onEnded { _ in isDragging = false }
                        )

                    DraftResponseView(draft: draft)
                        .frame(height: bottomHeight)
                }
            }
        }
        .background(Color.packetListAndDetailBackgroundColor)
    }

    private var editorPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TabRow(items: [
                    .init(tab: .params, title: "Params".localized, badge: count(draft.data.queryParams)),
                    .init(tab: .headers, title: "Headers".localized, badge: count(draft.data.headers)),
                    .init(tab: .body, title: "Body".localized, badge: bodyBadge),
                    .init(tab: .code, title: "Snippets".localized)
                ], selection: $editorTab)
                Spacer(minLength: 0)
                if draft.data.origin != nil {
                    originNote.lineLimit(1)
                }
            }
            .tabBar()

            switch editorTab {
            case .params:
                EditableKeyValueListView(
                    draft: draft,
                    keyPath: \.queryParams,
                    onURLRebuildNeeded: true
                )
            case .headers:
                EditableKeyValueListView(
                    draft: draft,
                    keyPath: \.headers,
                    onURLRebuildNeeded: false
                )
            case .body:
                BodyEditorView(draft: draft)
            case .code:
                DraftCodeView(draft: draft)
            }
        }
    }

    private func count(_ rows: [DraftKeyValue]) -> String? {
        let n = rows.filter { $0.enabled && !$0.key.isEmpty && !RequestDraftData.isTransportManaged($0.key) }.count
        return n > 0 ? "\(n)" : nil
    }

    private var bodyBadge: String? {
        if draft.data.bodyEncoding == .multipart {
            let n = draft.data.multipartParts.filter { $0.enabled && !$0.name.isEmpty }.count
            return n > 0 ? "\(n)" : nil
        }
        guard let data = draft.data.bodyBase64.flatMap({ Data(base64Encoded: $0) }), !data.isEmpty else { return nil }
        return OverviewRepresentation.formatBytes(data.count)
    }

    private var originNote: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(draft.data.isModifiedFromOrigin ? Color.statusOrange : Color.secondaryLabelColor.opacity(0.5))
                .frame(width: 6, height: 6)
            Text(draft.data.isModifiedFromOrigin ? "Edited from captured request".localized
                                                 : "Same as captured request".localized)
        }
        .font(.snag(.label))
        .foregroundStyle(Color.secondaryLabelColor)
    }

    private func send() {
        RequestSender.shared.send(draft)
    }
}
