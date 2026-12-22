import SwiftUI

struct DetailsTopBar: View {
    let packet: SnagPacket?
    @ObservedObject var languageManager = LanguageManager.shared
    @ObservedObject var secrets = SecretVisibility.shared
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(showsButtonTitles: true)
            bar(showsButtonTitles: false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func bar(showsButtonTitles: Bool) -> some View {
        HStack(spacing: 8) {
            // Method Badge
            Text(packet?.requestInfo?.requestMethod?.rawValue ?? "-")
                .font(.system(size: 11, weight: .regular))
                .fixedSize()
                .foregroundStyle(Color.primary.opacity(0.8))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.gray.opacity(0.2))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            
            // Status Badge
            if let status = packet?.requestInfo?.statusCode, !status.isEmpty, status != "---" {
                Text(Int(status).map { "\($0) \(shortStatusText(for: $0))" } ?? status)
                    .font(.system(size: 11, weight: .regular))
                    .fixedSize()
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(statusColor(for: status))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else if let packet, packet.requestInfo?.isAwaitingResponse == true {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if packet.hasTimedOut(now: context.date) {
                        Text("Timed out".localized)
                            .font(.system(size: 11, weight: .regular))
                            .fixedSize()
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.statusOrange)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .help("No response after %d seconds. The app may be paused in the background, or the request was lost.".localized(with: Int(SnagRequestInfo.responseTimeout)))
                    }
                }
            }

            // URL
            Text(secrets.url(packet?.requestInfo?.url) ?? "")
                .font(.system(size: 13, weight: .regular))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(Color(nsColor: ThemeColor.labelColor))
                .frame(minWidth: 120, idealWidth: 160, maxWidth: .infinity, alignment: .leading)

            Button(action: { secrets.isRevealed.toggle() }) {
                buttonLabel(secrets.isRevealed ? "Hide Secrets".localized : "Show Secrets".localized, icon: secrets.isRevealed ? "eye.slash" : "eye", showsTitle: showsButtonTitles)
            }
            .help("Show or hide tokens, passwords and cookies in every request (⇧⌘E)".localized)

            if let packet {
                Button(action: {
                    if let brief = packet.brief(now: Date()) { Pasteboard.copy(brief) }
                }) {
                    buttonLabel("Copy for AI".localized, icon: "doc.on.clipboard", showsTitle: showsButtonTitles)
                }
                .help("Copy this request as Markdown, with tokens, passwords and cookies hidden".localized)

                Button(action: {
                    let draft = ComposerController.shared.newDraft(from: packet)
                    SnagController.shared.selectCompose()
                    RequestSender.shared.send(draft)
                }) {
                    buttonLabel("Resend".localized, icon: "arrow.clockwise", showsTitle: showsButtonTitles)
                }
                .help("Send this request again as captured".localized)

                Button(action: {
                    _ = ComposerController.shared.newDraft(from: packet)
                    SnagController.shared.selectCompose()
                }) {
                    buttonLabel("Edit & Resend".localized, icon: "pencil.and.outline", showsTitle: showsButtonTitles)
                }
                .help("Open this request in the Composer".localized)
            }
        }
    }

    private func buttonLabel(_ title: String, icon: String, showsTitle: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            if showsTitle { Text(title).fixedSize() }
        }
        .font(.system(size: 11))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func statusColor(for code: String) -> Color {
        let normalizedCode = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if normalizedCode == "ERR" { return Color(red: 239/255, green: 68/255, blue: 68/255) } // Red
        if normalizedCode.hasPrefix("2") || normalizedCode == "200" { return Color(red: 34/255, green: 197/255, blue: 94/255) } // Green
        if normalizedCode.hasPrefix("3") { return Color(red: 245/255, green: 158/255, blue: 11/255) } // Orange/Yellow
        if normalizedCode.hasPrefix("4") || normalizedCode.hasPrefix("5") { return Color(red: 239/255, green: 68/255, blue: 68/255) } // Red
        return Color.secondary
    }

    private func shortStatusText(for code: Int) -> String {
        switch code {
        case 200: return "OK".localized
        case 201: return "Created".localized
        case 202: return "Accepted".localized
        case 204: return "No Content".localized
        case 301: return "Moved Permanently".localized
        case 302: return "Found".localized
        case 304: return "Not Modified".localized
        case 400: return "Bad Request".localized
        case 401: return "Unauthorized".localized
        case 403: return "Forbidden".localized
        case 404: return "Not Found".localized
        case 500: return "Internal Server Error".localized
        case 502: return "Bad Gateway".localized
        case 503: return "Service Unavailable".localized
        default: return HTTPURLResponse.localizedString(forStatusCode: code).capitalized
        }
    }
}
