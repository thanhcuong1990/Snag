import SwiftUI

struct CurlView: View {
    @ObservedObject var viewModel: CurlViewModel

    var body: some View {
        if viewModel.isLoading {
            ProgressView().controlSize(.small)
        } else {
            VStack(spacing: 0) {
                if viewModel.isTruncated {
                    NoticeBar(kind: .info, text: "cURL body is large. Truncated for performance.".localized) {
                        Button("Show Full".localized, action: viewModel.toggleFullBody).buttonStyle(.link)
                    }
                }
                CurlHighlightedTextView(text: viewModel.curlRepresentation?.rawString ?? "")
                    .padding(.vertical, 8)
                    .padding(.leading, 8)
            }
        }
    }
}
