import SwiftUI

struct DraftResponseView: View {
    @ObservedObject var draft: RequestDraft
    @ObservedObject var sender: RequestSender = RequestSender.shared
    @State private var selectedTab: ResponseTab = .body
    @State private var jsonRaw: Bool = false
    @State private var representation: DataRepresentation?

    enum ResponseTab: Hashable { case body, headers }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
        }
        .onChange(of: draft.lastRun?.finishedAt, initial: true) {
            representation = responseBodyData().flatMap {
                DataRepresentationParser.parse(data: $0, contentType: responseContentType())
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            TabRow(groups: [
                .init(title: "Response".localized, items: [
                    .init(tab: .body, title: "Body".localized, menuTitle: "Response Body".localized),
                    .init(tab: .headers, title: "Headers".localized, menuTitle: "Response Headers".localized)
                ])
            ], selection: $selectedTab)
            Spacer(minLength: 0)
            Group {
                if let status = draft.lastRun?.statusCode {
                    Text("\(status)").fontWeight(.semibold).foregroundStyle(Color.status("\(status)"))
                }
                if let duration = draft.lastRun?.durationMS {
                    Text(OverviewRepresentation.formatDuration(duration))
                }
                if let representation {
                    Text(BodySummary.text(representation))
                }
                if draft.lastRun?.responseBodyTruncated == true {
                    Text("(truncated)".localized).foregroundStyle(Color.statusOrange)
                }
                capturedResult
            }
            .font(.snag(.label).monospacedDigit())
            .foregroundStyle(Color.secondaryLabelColor)
            .lineLimit(1)
            if selectedTab == .body, representation?.type == .json {
                ToolbarIconButton(title: "Raw".localized, icon: "text.alignleft", isOn: jsonRaw) { jsonRaw.toggle() }
            }
            if selectedTab == .body, let representation {
                ToolbarIconButton(title: "Copy".localized, icon: "doc.on.doc") { copyResponseBody(representation) }
            }
        }
        .tabBar()
    }

    @ViewBuilder
    private var capturedResult: some View {
        if let origin = draft.data.origin, let code = origin.statusCode {
            HStack(spacing: 4) {
                Text("Captured:".localized)
                Text("\(code)").fontWeight(.semibold).foregroundStyle(Color.status("\(code)"))
                if let ms = origin.durationMS { Text(OverviewRepresentation.formatDuration(ms)) }
            }
            .help("Status and time of the request the app made".localized)
        }
    }

    @ViewBuilder
    private var content: some View {
        if sender.isSending(draftId: draft.id) {
            HStack {
                Spacer()
                ProgressView().controlSize(.small)
                Text("Sending…".localized)
                    .font(.snag(.label))
                    .foregroundStyle(Color.secondaryLabelColor)
                Spacer()
            }
            .frame(maxHeight: .infinity)
        } else if let err = draft.lastRun?.error {
            errorView(err)
        } else if draft.lastRun == nil {
            emptyState
        } else {
            switch selectedTab {
            case .body: bodyView
            case .headers: headersView
            }
        }
    }

    private var emptyState: some View {
        EmptyMessage(icon: "paperplane", title: "Not sent yet".localized,
                     detail: "Press Send to dispatch this request.".localized)
    }

    private func errorView(_ message: String) -> some View {
        EmptyMessage(icon: "exclamationmark.triangle", title: "Request failed.".localized,
                     detail: message, tint: .statusRed)
    }

    @ViewBuilder
    private var bodyView: some View {
        if let representation {
            BodyContentView(data: representation, isRaw: jsonRaw) { copyResponseBody(representation) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EmptyMessage(icon: "doc", title: "The response has no body".localized)
        }
    }

    private func responseBodyData() -> Data? {
        guard let b64 = draft.lastRun?.responseBodyBase64,
              let data = Data(base64Encoded: b64),
              !data.isEmpty else { return nil }
        return data
    }

    private func responseContentType() -> String? {
        let headers = draft.lastRun?.responseHeaders ?? [:]
        return headers.first(where: { $0.key.caseInsensitiveCompare("content-type") == .orderedSame })?.value
    }

    private func copyResponseBody(_ representation: DataRepresentation) {
        representation.copyToClipboard()
    }

    private var headersView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let headers = (draft.lastRun?.responseHeaders ?? [:]).toKeyValueArray()
                let nameWidth = NameColumn.width(for: headers.compactMap(\.key))
                ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                    KeyValueRow(name: header.key ?? "", value: header.value ?? "", copied: header.value ?? "",
                                nameWidth: nameWidth, isCode: true) {}
                }
            }
            .padding(.vertical, 4)
        }
    }
}
