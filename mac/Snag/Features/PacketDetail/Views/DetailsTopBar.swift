import SwiftUI

struct DetailsTopBar: View {
    let packet: SnagPacket?
    @ObservedObject var languageManager = LanguageManager.shared
    @ObservedObject var secrets = SecretVisibility.shared
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        HStack(spacing: 8) {
            // Method Badge
            Text(packet?.requestInfo?.requestMethod?.rawValue ?? "-")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(Color.primary.opacity(0.8))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.gray.opacity(0.2))
                .clipShape(RoundedRectangle(cornerRadius: 4))
            
            // Status Badge
            if let status = packet?.requestInfo?.statusCode, !status.isEmpty, status != "---" {
                let statusCodeInt = Int(status) ?? 0
                let statusText = shortStatusText(for: statusCodeInt)
                let fullStatus = "\(status) \(statusText)"
                
                Text(fullStatus)
                    .font(.system(size: 11, weight: .regular))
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
                .foregroundStyle(Color(nsColor: ThemeColor.labelColor))

            Spacer()

            Button(action: { secrets.isRevealed.toggle() }) {
                HStack(spacing: 4) {
                    Image(systemName: secrets.isRevealed ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                    Text(secrets.isRevealed ? "Hide Secrets".localized : "Show Secrets".localized)
                        .font(.system(size: 11))
                }
            }
            .help("Show or hide tokens, passwords and cookies in every request (⇧⌘E)".localized)

            if let packet {
                Button(action: {
                    if let brief = packet.brief(now: Date()) { Pasteboard.copy(brief) }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 11))
                        Text("Copy for AI".localized)
                            .font(.system(size: 11))
                    }
                }
                .help("Copy this request as Markdown, with tokens, passwords and cookies hidden".localized)

                Button(action: {
                    let draft = ComposerController.shared.newDraft(from: packet)
                    SnagController.shared.selectCompose()
                    RequestSender.shared.send(draft)
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                        Text("Resend".localized)
                            .font(.system(size: 11))
                    }
                }
                .help("Send this request again as captured".localized)

                Button(action: {
                    _ = ComposerController.shared.newDraft(from: packet)
                    SnagController.shared.selectCompose()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "pencil.and.outline")
                            .font(.system(size: 11))
                        Text("Edit & Resend".localized)
                            .font(.system(size: 11))
                    }
                }
                .help("Open this request in the Composer".localized)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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
