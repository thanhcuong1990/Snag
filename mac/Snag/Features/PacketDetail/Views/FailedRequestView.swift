import SwiftUI

/// Fills the response pane of a request that got no response.
struct FailedRequestView: View {
    /// Nil when the app's SDK does not report a reason.
    let error: String?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 24))
                .foregroundStyle(Color.statusRed)
            Text("No response".localized)
                .font(.system(size: 13, weight: .semibold))
            Text(error ?? "Update the app to Snag SDK 2.4.0 or later to see why.".localized)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Sits above a response that broke off after it started.
struct ResponseErrorBanner: View {
    let error: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.statusRed)
            Text(error)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.statusRed.opacity(0.12))
    }
}
