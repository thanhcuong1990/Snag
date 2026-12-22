import SwiftUI

/// Fills the response pane of a request that got no response.
struct FailedRequestView: View {
    /// Nil when the app's SDK does not report a reason.
    let error: String?

    var body: some View {
        EmptyMessage(icon: "exclamationmark.triangle", title: "No response".localized,
                     detail: error ?? "Update the app to Snag SDK 2.4.0 or later to see why.".localized,
                     tint: .statusRed)
    }
}
