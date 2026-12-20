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
        .background(Color(nsColor: ThemeColor.controlBackgroundColor))
    }

    private var editorPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                ComposerEditorTab(title: "Params".localized, badge: count(draft.data.queryParams),
                                  isSelected: editorTab == .params) { editorTab = .params }
                ComposerEditorTab(title: "Headers".localized, badge: count(draft.data.headers),
                                  isSelected: editorTab == .headers) { editorTab = .headers }
                ComposerEditorTab(title: "Body".localized, badge: bodyBadge,
                                  isSelected: editorTab == .body) { editorTab = .body }
                ComposerEditorTab(title: "Snippets".localized, badge: nil,
                                  isSelected: editorTab == .code) { editorTab = .code }
                Spacer()
                if draft.data.origin != nil {
                    originNote
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color(nsColor: ThemeColor.contentBarColor))

            Divider()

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
                .fill(draft.data.isModifiedFromOrigin ? Color.statusOrange : Color.secondary.opacity(0.5))
                .frame(width: 6, height: 6)
            Text(draft.data.isModifiedFromOrigin ? "Edited from captured request".localized
                                                 : "Same as captured request".localized)
        }
        .font(.system(size: 10))
        .foregroundStyle(Color.secondary)
    }

    private func send() {
        RequestSender.shared.send(draft)
    }
}

struct ComposerEditorTab: View {
    let title: String
    let badge: String?
    let isSelected: Bool
    let action: () -> Void

    private static let accentOrange = Color(red: 232/255, green: 85/255, blue: 53/255)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                if let badge = badge {
                    Text(badge)
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
            .foregroundStyle(isSelected ? Self.accentOrange : Color.secondary)
            .padding(.vertical, 4)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(isSelected ? Self.accentOrange : Color.clear)
                    .frame(height: 2)
                    .offset(y: 5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
