import SwiftUI

struct SettingsView: View {
    @ObservedObject private var settings = SettingsManager.shared
    @ObservedObject private var languages = LanguageManager.shared
    @ObservedObject private var position = DetailsPosition.shared
    @State private var secretNames = SecretVisibility.shared.extraNames.joined(separator: ", ")
    @FocusState private var isEditingNames: Bool

    var body: some View {
        Form {
            Section {
                Picker("Appearance".localized, selection: $settings.appearanceMode) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                Picker("Language".localized, selection: $languages.currentLanguage) {
                    ForEach(LanguageManager.Language.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Request details".localized, selection: $position.prefersBeside) {
                    Text("Below the list".localized).tag(false)
                    Text("Right of the list".localized).tag(true)
                }
            }
            Section {
                Toggle("Only show devices on this Mac".localized, isOn: $settings.showOnlyLocalDevices)
            }
            Section {
                TextField("Also hide values named".localized, text: $secretNames, prompt: Text(verbatim: "customer_id, otp_code"))
                    .focused($isEditingNames)
                    .onSubmit(saveSecretNames)
                    .onChange(of: isEditingNames) { _, isEditing in if !isEditing { saveSecretNames() } }
                    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in saveSecretNames() }
            } footer: {
                Text("Separate names with commas. Snag already hides Authorization, Cookie, session and device IDs, and names containing token, secret, password or api key, in headers, query strings, forms and JSON.".localized)
                    .font(.snag(.label))
                    .foregroundStyle(Color.secondaryLabelColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            AIToolsSection()
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .tint(.snagAccent)
    }

    /// Saved once the names are complete, because half a name can match values it should not.
    private func saveSecretNames() {
        SecretVisibility.shared.setExtraNames(from: secretNames)
    }
}

@MainActor
final class SettingsWindowController: NSObject {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    @objc func show(_ sender: Any?) {
        let window = window ?? makeWindow()
        self.window = window
        window.title = "Settings".localized
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
