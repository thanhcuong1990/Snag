import SwiftUI

struct DetailsView: View {
    @ObservedObject var viewModelWrapper: DetailViewModelWrapper
    @ObservedObject var languageManager = LanguageManager.shared
    @ObservedObject private var secrets = SecretVisibility.shared

    @AppStorage(SnagConstants.detailTabKey) private var tab: DetailTab = .response
    @State private var isRaw = false

    // These outlive the open tab and follow the selection.
    @StateObject private var requestHeaders = RequestHeadersViewModel()
    @StateObject private var query = RequestParametersViewModel()
    @StateObject private var requestBody = RequestBodyViewModel()
    @StateObject private var responseHeaders = ResponseHeadersViewModel()
    @StateObject private var responseBody = ResponseDataViewModel()
    @StateObject private var curl = CurlViewModel()

    private var info: SnagRequestInfo? { viewModelWrapper.packet?.requestInfo }

    var body: some View {
        Group {
            if let packet = viewModelWrapper.packet {
                VStack(spacing: 0) {
                    DetailsTopBar(packet: packet)
                    tabs
                    if let failure { NoticeBar(kind: .failure, text: failure) }
                    content(packet)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                EmptyMessage(icon: "sidebar.squares.right", title: "No request selected".localized,
                             detail: "Select a request to see its response, headers and timing.".localized)
            }
        }
        .background(DetailsTheme.backgroundColor)
        .tint(.snagAccent)
        .onAppear {
            [requestHeaders, query, responseHeaders].forEach {
                $0.register()
                $0.didSelectPacket()
            }
            [requestBody, responseBody].forEach {
                $0.register()
                $0.didSelectPacket()
            }
            curl.register()
            curl.update()
        }
    }

    private var tabs: some View {
        HStack(spacing: 8) {
            TabRow(items: [
                .init(tab: .response, title: "Response".localized),
                .init(tab: .headers, title: "Headers".localized),
                .init(tab: .request, title: "Request".localized),
                .init(tab: .query, title: "Query".localized, badge: query.items.isEmpty ? nil : "\(query.items.count)"),
                .init(tab: .overview, title: "Overview".localized),
                .init(tab: .curl, title: "cURL".localized)
            ], selection: $tab)
            Spacer(minLength: 0)
            if let data = shownBody?.dataRepresentation {
                Text(BodySummary.text(data))
                    .font(.snag(.label).monospacedDigit())
                    .foregroundStyle(Color.secondaryLabelColor)
                    .lineLimit(1)
            }
            if canShowRaw {
                ToolbarIconButton(title: "Raw".localized, icon: "text.alignleft", isOn: isRaw) { isRaw.toggle() }
            }
            ToolbarIconButton(title: "Copy".localized, icon: "doc.on.doc", action: copy)
                .disabled(!canCopy)
        }
        .tabBar()
    }

    @ViewBuilder
    private func content(_ packet: SnagPacket) -> some View {
        switch tab {
        case .response:
            if info?.failedWithoutResponse == true {
                FailedRequestView(error: info?.error.map(secrets.text))
            } else {
                DataDetailView(viewModel: responseBody, isRaw: isRaw, emptyTitle: emptyResponse)
            }
        case .headers:
            KeyValueSections(sections: [
                .init(title: "Response Headers".localized, viewModel: responseHeaders),
                .init(title: "Request Headers".localized, viewModel: requestHeaders)
            ], isRaw: isRaw, emptyTitle: "No headers".localized)
        case .request:
            DataDetailView(viewModel: requestBody, isRaw: isRaw, emptyTitle: "This request has no body".localized)
        case .query:
            KeyValueSections(sections: [.init(title: nil, viewModel: query)], isRaw: isRaw,
                             emptyTitle: "This request has no query".localized)
        case .overview:
            OverviewView(packet: packet)
        case .curl:
            CurlView(viewModel: curl)
        }
    }

    /// Why the request failed, unless the open tab already says so.
    private var failure: String? {
        guard let info, !(info.failedWithoutResponse && tab == .response) else { return nil }
        return info.error.map(secrets.text) ?? (info.failedWithoutResponse ? "No response".localized : nil)
    }

    private var emptyResponse: String {
        if info?.isAwaitingResponse == true { return "Waiting for the response".localized }
        return (info?.isResponseBodyIncomplete == true ? "The body was not captured" : "The response has no body").localized
    }

    // MARK: - What applies to the open tab

    private var shownBody: DataViewModel? {
        switch tab {
        case .response: responseBody
        case .request: requestBody
        default: nil
        }
    }

    private var canShowRaw: Bool {
        switch tab {
        case .response, .request: shownBody?.dataRepresentation?.type == .json
        case .headers: !responseHeaders.items.isEmpty || !requestHeaders.items.isEmpty
        case .query: !query.items.isEmpty
        case .overview, .curl: false
        }
    }

    private var canCopy: Bool {
        switch tab {
        case .response, .request: shownBody?.dataRepresentation != nil
        case .headers, .query: canShowRaw
        case .overview, .curl: info != nil
        }
    }

    private func copy() {
        switch tab {
        case .response, .request:
            shownBody?.copyToClipboard()
        case .headers:
            Pasteboard.copy([responseHeaders, requestHeaders]
                .compactMap { $0.keyValueRepresentation?.rawString }.joined(separator: "\n\n"))
        case .query:
            query.copyToClipboard()
        case .overview:
            guard let info = viewModelWrapper.packet?.displayInfo else { return }
            Pasteboard.copy(OverviewRepresentation.generateOverviewText(requestInfo: info))
        case .curl:
            curl.copyCURLToClipboard()
        }
    }
}

enum BodySummary {
    /// The size, after the dimensions of an image.
    @MainActor static func text(_ data: DataRepresentation) -> String {
        let size = OverviewRepresentation.formatBytes(data.originalData?.count ?? 0)
        guard let image = (data as? DataImageRepresentation)?.image else { return size }
        return "\(Int(image.size.width))×\(Int(image.size.height)), \(size)"
    }
}
