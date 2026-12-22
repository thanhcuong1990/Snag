import SwiftUI

/// Fills a pane that has nothing to show, and says why.
struct EmptyMessage<Actions: View>: View {
    let icon: String
    let title: String
    var detail: String?
    var tint: Color = .secondaryLabelColor
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.snag(.symbol, .light))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title)
                .font(.snag(.title, .semibold))
            if let detail {
                Text(detail)
                    .font(.snag(.label))
                    .foregroundStyle(Color.secondaryLabelColor)
                    .textSelection(.enabled)
            }
            actions.padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .padding(16)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmptyMessage where Actions == EmptyView {
    init(icon: String, title: String, detail: String? = nil, tint: Color = .secondaryLabelColor) {
        self.init(icon: icon, title: title, detail: detail, tint: tint) { EmptyView() }
    }
}

/// A line above content that needs an explanation.
struct NoticeBar<Actions: View>: View {
    enum Kind {
        case info, failure

        var icon: String { self == .info ? "info.circle" : "exclamationmark.triangle.fill" }
        var tint: Color { self == .info ? .snagAccent : .statusRed }
    }

    let kind: Kind
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: kind.icon)
                .foregroundStyle(kind.tint)
                .accessibilityHidden(true)
            Text(text).textSelection(.enabled)
            Spacer(minLength: 0)
            actions
        }
        .font(.snag(.label))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(kind.tint.opacity(0.12))
    }
}

extension NoticeBar where Actions == EmptyView {
    init(kind: Kind, text: String) {
        self.init(kind: kind, text: text) { EmptyView() }
    }
}
