import SwiftUI

/// How AI tools and scripts reach Snag, and what they may do.
struct AIToolsSection: View {
    @ObservedObject private var settings = SettingsManager.shared
    @State private var copied: AIToolSetup.Target?

    var body: some View {
        Section {
            switch AIToolSetup.bundled() {
            case .ready(let setup):
                ForEach(AIToolSetup.Target.allCases, id: \.self) { target in
                    LabeledContent(target.title) {
                        Button(copied == target ? "Copied".localized : target.action) {
                            Pasteboard.copy(setup.text(for: target))
                            copied = target
                        }
                    }
                }
            case .temporaryLocation:
                Text("Move Snag to your Applications folder and open it from there to connect an AI tool.".localized)
            }
        } header: {
            Text("Connect an AI tool".localized)
        } footer: {
            footer("Run the command in Terminal, or paste the JSON into the tool’s MCP settings. The tool can then read captured requests and logs, and mock responses. Secrets are hidden unless it asks to see them.".localized)
        }
        Section {
            Toggle("Collect logs while the Logs tab is closed".localized, isOn: $settings.keepsCollectingLogs)
            Toggle("Let AI tools and scripts resend requests".localized, isOn: $settings.allowsResendQueries)
        } footer: {
            footer("Otherwise, logs start when a tool first asks for them. A resent request is real and can change data. It goes only to the server it was captured from, and is marked RESENT.".localized)
        }
    }

    private func footer(_ text: String) -> some View {
        Text(text)
            .font(.snag(.label))
            .foregroundStyle(Color.secondaryLabelColor)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What a tool needs to start the MCP server inside this copy of Snag.
struct AIToolSetup {

    enum Target: CaseIterable {
        case claudeCode, codex, other

        var title: String {
            switch self {
            case .claudeCode: "Claude Code"
            case .codex: "Codex"
            case .other: "Cursor, Claude Desktop and others".localized
            }
        }

        var action: String {
            (self == .other ? "Copy JSON" : "Copy Command").localized
        }
    }

    enum Availability {
        case ready(AIToolSetup)
        /// macOS runs a downloaded app from a random folder until it is moved.
        case temporaryLocation
    }

    let scriptPath: String

    static func bundled() -> Availability {
        guard let script = Bundle.main.url(forResource: "snag-query", withExtension: nil) else {
            preconditionFailure("Snag was built without snag-query")
        }
        return script.path.contains("/AppTranslocation/") ? .temporaryLocation : .ready(AIToolSetup(scriptPath: script.path))
    }

    func text(for target: Target) -> String {
        switch target {
        case .claudeCode: "claude mcp add --scope user snag -- \(quotedPath) mcp"
        case .codex: "codex mcp add snag -- \(quotedPath) mcp"
        case .other: json
        }
    }

    private var quotedPath: String {
        "'" + scriptPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private var json: String {
        let server: [String: Any] = ["command": scriptPath, "args": ["mcp"]]
        do {
            let data = try JSONSerialization.data(
                withJSONObject: ["mcpServers": ["snag": server]], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self)
        } catch {
            preconditionFailure("A path and a word failed to encode: \(error)")
        }
    }
}
