import SwiftUI

struct DataDetailView: View {
    @ObservedObject var viewModel: DataViewModel
    let isRaw: Bool
    let emptyTitle: String

    var body: some View {
        if viewModel.isLoading {
            ProgressView().controlSize(.small)
        } else if let data = viewModel.dataRepresentation {
            BodyContentView(data: data, isRaw: isRaw, copy: viewModel.copyToClipboard)
        } else {
            EmptyMessage(icon: "doc", title: emptyTitle)
        }
    }
}

/// A body as an image, a JSON tree or text.
struct BodyContentView: View {
    let data: DataRepresentation
    let isRaw: Bool
    let copy: () -> Void
    @State private var showsLargeText = false

    private static let jsonTreeLimit = 500 * 1024
    private static let textLimit = 1024 * 1024

    private var size: Int { data.originalData?.count ?? 0 }

    var body: some View {
        switch data.type ?? .text {
        case .image:
            if let image = (data as? DataImageRepresentation)?.image {
                ImageContentView(image: image)
            } else {
                ImageContentView(data: data.originalData)
            }
        case .json where !isRaw && size <= Self.jsonTreeLimit:
            JSONWebView(jsonString: data.rawString ?? "")
        case .json where !isRaw:
            VStack(spacing: 0) {
                NoticeBar(kind: .info, text: String(
                    format: "JSON is large (%@). Pretty tree-view is disabled for performance.".localized,
                    OverviewRepresentation.formatBytes(size)))
                text
            }
        case .binary:
            EmptyMessage(icon: "doc.zipper", title: "Binary Data".localized,
                         detail: String(format: "Size: %@".localized, OverviewRepresentation.formatBytes(size))) {
                Button("Copy".localized, action: copy)
            }
        default:
            text
        }
    }

    @ViewBuilder
    private var text: some View {
        if size > Self.textLimit && !showsLargeText {
            EmptyMessage(
                icon: "doc.text", title: "This text is very large".localized,
                detail: "Showing %@ may slow Snag down.".localized(with: OverviewRepresentation.formatBytes(size))) {
                HStack {
                    Button("Copy".localized, action: copy)
                    Button("Show Anyway".localized) { showsLargeText = true }
                }
            }
        } else {
            CodeTextView(text: data.rawString ?? "")
        }
    }
}
