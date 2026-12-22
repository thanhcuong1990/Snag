import SwiftUI

struct MocksView: View {
    @ObservedObject private var store = MockStore.shared
    @ObservedObject private var controller = MocksWindowController.shared

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                list
                Divider()
                footer
            }
            .frame(minWidth: 280, idealWidth: 320, maxWidth: 380)

            Group {
                if let draft = Binding($controller.draft) {
                    MockEditorView(draft: draft).id(draft.wrappedValue.id)
                } else {
                    hint
                }
            }
            .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
        }
        .tint(.snagAccent)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(store.rules) { rule in
                    MockRowView(rule: rule, isSelected: rule.id == controller.draft?.id)
                        .onTapGesture { controller.draft = MockRuleDraft(rule) }
                        .contextMenu {
                            Button("Delete".localized) { delete(rule) }
                        }
                    Divider()
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: ThemeColor.packetListAndDetailBackgroundColor))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem = store.problem {
                Text(problem).foregroundStyle(Color.statusRed)
            }
            HStack {
                Text("Mocks stop when Snag quits.".localized).foregroundStyle(Color.secondaryLabelColor)
                Spacer()
                Button("Turn All Off".localized) { store.setOn(false, id: nil) }
                    .disabled(store.onCount == 0)
            }
        }
        .font(.snag(.label))
        .padding(10)
    }

    private var hint: some View {
        EmptyMessage(
            icon: "theatermasks",
            title: store.rules.isEmpty ? "No mocks yet".localized : "No mock selected".localized,
            detail: "Right-click a request and choose Mock Response… to change what the app receives.".localized)
    }

    private func delete(_ rule: MockRule) {
        store.remove(id: rule.id)
        if controller.draft?.id == rule.id { controller.draft = nil }
    }
}

private struct MockRowView: View {
    let rule: MockRule
    let isSelected: Bool
    @ObservedObject private var secrets = SecretVisibility.shared

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { rule.isOn },
                set: { MockStore.shared.setOn($0, id: rule.id) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .help("Return this response instead of the server’s".localized)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(rule.method ?? "ANY") \(secrets.url(rule.url) ?? rule.url)")
                    .font(.snag(.body, .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(details)
                    .font(.snag(.label))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondaryLabelColor)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .opacity(rule.isOn || isSelected ? 1 : 0.6)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isSelected ? Color.snagAccent : Color.clear)
        .contentShape(Rectangle())
    }

    private var details: String {
        let delay = rule.delayMs > 0 ? " · \(rule.delayMs) ms" : ""
        return "\(rule.statusCode)\(delay) · \(rule.target.title)"
    }
}

private struct MockEditorView: View {
    @Binding var draft: MockRuleDraft
    @ObservedObject private var store = MockStore.shared
    @State private var error: String?

    private var saved: MockRule? { store.rules.first { $0.id == draft.id } }

    private var hasChanges: Bool {
        guard let saved, let edited = try? draft.makeRule() else { return true }
        var same = edited
        same.isOn = saved.isOn
        return MockRuleDraft(same) != MockRuleDraft(saved)
    }

    private var isUnsupported: Bool {
        guard let key = draft.target.clientKey else { return false }
        return SnagController.shared.knownDevice(clientKey: key)?.device.supportsMocks == false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(draft.target.title)
                .font(.snag(.body))
                .foregroundStyle(Color.secondaryLabelColor)
            if isUnsupported {
                warning(MockRule.unsupportedMessage(draft.target.appName ?? draft.target.bundleId))
            }
            if draft.isBodyCut {
                warning("Snag did not capture all of this body. Complete it before you save.".localized)
            }
            match
            response
            Text("Headers".localized).font(.snag(.label, .semibold))
            EditableCodeTextView(text: $draft.headers)
                .frame(height: 90)
            Text("Body".localized).font(.snag(.label, .semibold))
            bodyEditor
            actions
        }
        .padding(16)
    }

    private var match: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Picker("Method".localized, selection: $draft.method) {
                    Text("Any".localized).tag(String?.none)
                    ForEach(MockRule.methods, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .labelsHidden()
                .frame(width: 96)
                TextField("https://api.example.com/v1/cart", text: $draft.url)
                    .font(.snag(.body).monospaced())
                    .accessibilityLabel("URL".localized)
            }
            Text("* matches any text. Without a ? the query is ignored.".localized)
                .font(.snag(.label))
                .foregroundStyle(Color.secondaryLabelColor)
        }
    }

    private var response: some View {
        HStack(spacing: 8) {
            Text("Status".localized)
            TextField("200", text: $draft.status)
                .frame(width: 60)
                .accessibilityLabel("Status".localized)
            Menu("Common".localized) {
                ForEach([200, 204, 400, 401, 403, 404, 422, 429, 500, 503], id: \.self) { code in
                    Button("\(code) \(HTTPURLResponse.localizedString(forStatusCode: code).capitalized)") {
                        draft.status = String(code)
                    }
                }
            }
            .fixedSize()
            Spacer().frame(width: 16)
            Text("Delay".localized)
            TextField("0", text: $draft.delay)
                .frame(width: 70)
                .accessibilityLabel("Delay in milliseconds".localized)
            Text("ms")
            Spacer()
        }
        .font(.snag(.body))
    }

    @ViewBuilder
    private var bodyEditor: some View {
        if let binary = draft.binaryBody {
            VStack(spacing: 8) {
                Text("Binary body, %d bytes".localized(with: binary.count)).foregroundStyle(Color.secondaryLabelColor)
                Button("Replace with Text".localized) { draft.binaryBody = nil }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EditableCodeTextView(text: $draft.body, highlightJSON: true)
                .frame(maxHeight: .infinity)
        }
    }

    private var actions: some View {
        HStack {
            if let error {
                Text(error).font(.snag(.label)).foregroundStyle(Color.statusRed)
            }
            Spacer()
            if saved != nil {
                Button("Delete".localized) {
                    store.remove(id: draft.id)
                    MocksWindowController.shared.draft = nil
                }
            }
            Button(saved == nil ? "Turn On Mock".localized : "Save".localized, action: save)
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!hasChanges)
        }
    }

    private func save() {
        do {
            var rule = try draft.makeRule()
            rule.isOn = saved?.isOn ?? true
            draft = MockRuleDraft(try store.save(rule))
            error = nil
        } catch {
            self.error = error.message
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.snag(.label))
            .foregroundStyle(Color.statusOrange)
    }
}

/// Opens the Mocks window and shows how many mocks are on.
struct MocksButton: View {
    @ObservedObject private var store = MockStore.shared

    var body: some View {
        HStack(spacing: 0) {
            ToolbarIconButton(
                title: store.onCount > 0 ? "%d mocks are on".localized(with: store.onCount) : "Mocks".localized,
                icon: store.onCount > 0 ? "theatermasks.fill" : "theatermasks", isOn: store.onCount > 0) {
                MocksWindowController.shared.show(nil)
            }
            if store.onCount > 0 {
                Text("\(store.onCount)")
                    .font(.snag(.label, .medium))
                    .foregroundStyle(Color.snagAccent)
                    .accessibilityHidden(true)
            }
        }
    }
}
