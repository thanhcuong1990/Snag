import AppKit
import UniformTypeIdentifiers

/// Asks where to save captured requests as a HAR file, and writes it.
@MainActor
enum HARExport {

    static func save(_ packets: [SnagPacket], name: String?) {
        let calls = packets.compactMap { packet in
            packet.requestInfo.map { CapturedHARExporter.Call(info: $0, startedAt: packet.startedAt) }
        }
        guard !calls.isEmpty else { return }
        let secrets = SecretVisibility.shared
        let rules = secrets.isRevealed ? nil : secrets.rules
        let panel = NSSavePanel()
        panel.title = "Export as HAR".localized
        panel.allowedContentTypes = [UTType(filenameExtension: "har") ?? .json]
        panel.nameFieldStringValue = (name ?? "snag") + ".har"
        panel.message = (calls.count == 1 ? "1 request".localized : "%lld requests".localized(with: calls.count)) + ". "
            + (rules == nil
                ? "Tokens, passwords and cookies are included, because secrets are shown.".localized
                : "Tokens, passwords and cookies are hidden. Show secrets first to include them.".localized)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            Task {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try CapturedHARExporter.write(calls, to: url, rules: rules, appVersion: version)
                    }.value
                } catch {
                    NSAlert(error: error).runModal()
                }
            }
        }
    }
}
