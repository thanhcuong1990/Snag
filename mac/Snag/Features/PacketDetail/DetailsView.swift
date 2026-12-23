import SwiftUI

struct DetailsView: View {
    @ObservedObject var viewModelWrapper: DetailViewModelWrapper
    @ObservedObject var languageManager = LanguageManager.shared
    @ObservedObject private var secrets = SecretVisibility.shared

    @AppStorage(SnagConstants.detailTabKey) private var tab: DetailTab = .responseBody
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
            TabRow(groups: [
                .init(title: nil, items: [.init(tab: .overview, title: "Overview".localized)]),
                .init(title: "Request".localized, items: [
                    .init(tab: .requestBody, title: "Body".localized, menuTitle: "Request Body".localized),
                    .init(tab: .requestHeaders, title: "Headers".localized, badge: count(requestHeaders),
                          menuTitle: "Request Headers".localized),
                    .init(tab: .query, title: "Query".localized, badge: count(query)),
                    .init(tab: .curl, title: "cURL".localized)
                ]),
                .init(title: "Response".localized, items: [
                    .init(tab: .responseBody, title: "Body".localized, menuTitle: "Response Body".localized),
                    .init(tab: .responseHeaders, title: "Headers".localized, badge: count(responseHeaders),
                          menuTitle: "Response Headers".localized)
                ])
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
        case .responseBody:
            if info?.failedWithoutResponse == true {
                FailedRequestView(error: info?.error.map(secrets.text))
            } else {
                DataDetailView(viewModel: responseBody, isRaw: isRaw, emptyTitle: emptyResponse)
            }
        case .responseHeaders:
            KeyValueList(viewModel: responseHeaders, isRaw: isRaw, emptyTitle: "No headers".localized)
        case .requestBody:
            DataDetailView(viewModel: requestBody, isRaw: isRaw, emptyTitle: "This request has no body".localized)
        case .requestHeaders:
            KeyValueList(viewModel: requestHeaders, isRaw: isRaw, emptyTitle: "No headers".localized)
        case .query:
            KeyValueList(viewModel: query, isRaw: isRaw, emptyTitle: "This request has no query".localized)
        case .overview:
            OverviewView(packet: packet)
        case .curl:
            CurlView(viewModel: curl)
        }
    }

    /// Why the request failed, unless the open tab already says so.
    private var failure: String? {
        guard let info, !(info.failedWithoutResponse && tab == .responseBody) else { return nil }
        return info.error.map(secrets.text) ?? (info.failedWithoutResponse ? "No response".localized : nil)
    }

    private var emptyResponse: String {
        if info?.isAwaitingResponse == true { return "Waiting for the response".localized }
        return (info?.isResponseBodyIncomplete == true ? "The body was not captured" : "The response has no body").localized
    }

    // MARK: - What applies to the open tab

    private var shownBody: DataViewModel? {
        switch tab {
        case .responseBody: responseBody
        case .requestBody: requestBody
        default: nil
        }
    }

    private var shownRows: KeyValueViewModel? {
        switch tab {
        case .responseHeaders: responseHeaders
        case .requestHeaders: requestHeaders
        case .query: query
        default: nil
        }
    }

    private func count(_ rows: KeyValueViewModel) -> String? {
        rows.items.isEmpty ? nil : "\(rows.items.count)"
    }

    private var canShowRaw: Bool {
        shownBody?.dataRepresentation?.type == .json || shownRows?.items.isEmpty == false
    }

    private var canCopy: Bool {
        switch tab {
        case .responseBody, .requestBody: shownBody?.dataRepresentation != nil
        case .responseHeaders, .requestHeaders, .query: canShowRaw
        case .overview, .curl: info != nil
        }
    }

    private func copy() {
        switch tab {
        case .responseBody, .requestBody:
            shownBody?.copyToClipboard()
        case .responseHeaders, .requestHeaders, .query:
            shownRows?.copyToClipboard()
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
        // An SVG can declare a size that no Int holds.
        return String(format: "%.0f×%.0f, ", image.size.width, image.size.height) + size
    }
}
