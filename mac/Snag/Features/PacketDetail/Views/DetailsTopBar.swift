import SwiftUI

struct DetailsTopBar: View {
    @ObservedObject var packet: SnagPacket
    @ObservedObject var languageManager = LanguageManager.shared
    @ObservedObject private var secrets = SecretVisibility.shared

    var body: some View {
        HStack(spacing: 10) {
            // The path matters more than the words after the status code.
            ViewThatFits(in: .horizontal) {
                summary(showsReason: true).fixedSize()
                summary(showsReason: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button("Resend".localized, systemImage: "arrow.clockwise") { RequestActions.resend(packet) }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .help("Send this request again as captured".localized)
            Menu {
                RequestActions(packet: packet)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.snag(.body))
                    .foregroundStyle(Color.secondaryLabelColor)
                    .frame(width: 26, height: 22)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More Actions".localized)
            .accessibilityLabel("More Actions".localized)
            DetailsPositionButton()
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        // Tinted like the selected row, so it does not read as one more request in the list.
        .background(Color.snagAccent.opacity(0.18))
        .background(Color.bar)
    }

    private func summary(showsReason: Bool) -> some View {
        let url = secrets.url(packet.requestInfo?.url) ?? ""
        let title = RequestTitle(url: url)
        let method = packet.requestInfo?.requestMethod?.rawValue
        return HStack(spacing: 10) {
            status(showsReason: showsReason)
            Text(method ?? "")
                .font(.snag(.label, .semibold))
                .foregroundStyle(Color.method(method))
                .fixedSize()
            VStack(alignment: .leading, spacing: 1) {
                Text(title.name)
                    .font(.snag(.title, .semibold))
                    .truncationMode(.middle)
                Text(title.detail)
                    .font(.snag(.label))
                    .foregroundStyle(Color.secondaryLabelColor)
                    .truncationMode(.tail)
            }
            .lineLimit(1)
            .textSelection(.enabled)
            .help(url)
        }
    }

    /// The status, colored as in the list, with its meaning when there is room.
    private func status(showsReason: Bool) -> some View {
        HStack(spacing: 4) {
            RequestStatusText(packet: packet)
            if showsReason, let code = packet.requestInfo?.statusCode.flatMap(Int.init) {
                Text(code == 200 ? "OK".localized : HTTPURLResponse.localizedString(forStatusCode: code).capitalized)
                    .font(.snag(.label))
                    .foregroundStyle(Color.status(String(code)))
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: Radius.badge).fill(tint.opacity(0.16)))
        .background(RoundedRectangle(cornerRadius: Radius.badge).fill(Color.packetListAndDetailBackgroundColor))
    }

    private var tint: Color {
        packet.requestInfo?.isAwaitingResponse == true ? .secondaryLabelColor : .status(packet.requestInfo?.statusCode)
    }
}

/// Where the details go. A narrow window always shows them below the list.
@MainActor
final class DetailsPosition: ObservableObject {
    static let shared = DetailsPosition()
    static let minimumWidth: CGFloat = 900

    @Published var prefersBeside = UserDefaults.standard.bool(forKey: SnagConstants.detailsBesideListKey) {
        didSet { UserDefaults.standard.set(prefersBeside, forKey: SnagConstants.detailsBesideListKey) }
    }
    @Published var hasRoom = true

    var isBeside: Bool { prefersBeside && hasRoom }
}

private struct DetailsPositionButton: View {
    @ObservedObject private var position = DetailsPosition.shared

    var body: some View {
        ToolbarIconButton(
            title: !position.hasRoom ? "Widen the window to show details on the right".localized
                : position.isBeside ? "Show Details Below".localized : "Show Details on the Right".localized,
            icon: position.isBeside ? "rectangle.split.1x2" : "rectangle.split.2x1") {
            position.prefersBeside.toggle()
        }
        .disabled(!position.hasRoom)
    }
}
