import SwiftUI

struct SimulationView: View {
    @ObservedObject private var controller = SimulationController.shared
    @ObservedObject private var store = SimulationStore.shared
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(spacing: 0) {
            AppRunBar(side: $controller.run, count: controller.count, choosesRun: controller.tab == .replay)
            HStack {
                Picker("", selection: $controller.tab) {
                    ForEach(SimulationController.Tab.allCases) { Text($0.rawValue.localized).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
            }
            .controlSize(.small)
            .toolbarRow()
            Divider()
            if let problem = controller.problem ?? store.problem { NoticeBar(kind: .failure, text: problem) }
            if let device = controller.run.device, controller.target != nil {
                SimulationTabs(device: device)
            } else {
                EmptyMessage(icon: "iphone", title: "No app yet".localized,
                             detail: "Open an app that uses the Snag SDK, then choose it above.".localized)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.packetListAndDetailBackgroundColor)
        .tint(.snagAccent)
    }

    private var footer: some View {
        HStack {
            Text("The app is back to normal when you turn this off, or when Snag quits.".localized)
                .foregroundStyle(Color.secondaryLabelColor)
            Spacer()
            Button("Turn All Off".localized, action: store.turnAllOff).disabled(store.active.isEmpty)
        }
        .controlSize(.small)
        .font(.snag(.label))
        .toolbarRow()
    }
}

private struct SimulationTabs: View {
    @ObservedObject var device: SnagDeviceController
    @ObservedObject private var controller = SimulationController.shared

    private var isUnsupported: Bool { device.supportsSimulation == false }

    var body: some View {
        VStack(spacing: 0) {
            if isUnsupported {
                NoticeBar(kind: .failure, text: SimulationStore.unsupportedMessage(controller.target?.title ?? ""))
            }
            switch controller.tab {
            case .badDay: BadDayView(isDisabled: isUnsupported)
            case .replay: ReplayView(isDisabled: isUnsupported)
            }
        }
    }
}

private struct BadDayView: View {
    let isDisabled: Bool
    @ObservedObject private var controller = SimulationController.shared
    @ObservedObject private var store = SimulationStore.shared

    var body: some View {
        let isOn = controller.active?.badDay != nil
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isOn ? "Bad day is on".localized : "Bad day is off".localized).font(.snag(.title, .semibold))
                Text(controller.active?.badDay?.summary
                    ?? "See how the app copes when its network or server has problems.".localized)
                    .font(.snag(.label))
                    .foregroundStyle(isOn ? Color.statusOrange : Color.secondaryLabelColor)
            }
            HStack(spacing: 8) {
                ForEach(BadDayDraft.presets) { preset in
                    Button {
                        var draft = BadDayDraft(preset.badDay)
                        draft.url = controller.draft.url
                        controller.draft = draft
                    } label: {
                        Label(preset.name.localized, systemImage: preset.icon)
                    }
                }
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                row("Delay", $controller.draft.delay, unit: "ms", width: 70, note: "Added to every request")
                row("Lost Connections", $controller.draft.lost, unit: "%", width: 70, note: "The app gets no response")
                row("Server Errors", $controller.draft.errors, unit: "%", width: 70, note: "The request does not reach the server")
                row("Status Codes", $controller.draft.codes, unit: "", width: 160, note: "One of these, at random")
                GridRow {
                    Text("Only URL".localized)
                    TextField("", text: $controller.draft.url, prompt: Text(verbatim: "*/v1/cart*"))
                        .font(.snag(.body).monospaced())
                        .accessibilityLabel("Only URL".localized)
                        .gridCellColumns(2)
                }
            }
            .font(.snag(.body))
            HStack {
                Spacer()
                if isOn { Button("Turn Off".localized, action: controller.turnOffBadDay) }
                Button(isOn ? "Update".localized : "Turn On".localized, action: controller.turnOnBadDay)
                    .buttonStyle(.borderedProminent)
                    .disabled(isDisabled)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }

    private func row(_ title: String, _ text: Binding<String>, unit: String, width: CGFloat, note: String) -> some View {
        GridRow {
            Text(title.localized)
            HStack(spacing: 4) {
                TextField("", text: text).frame(width: width).accessibilityLabel(title.localized)
                Text(unit).foregroundStyle(Color.secondaryLabelColor)
            }
            Text(note.localized)
                .font(.snag(.label))
                .foregroundStyle(Color.secondaryLabelColor)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ReplayView: View {
    let isDisabled: Bool
    @ObservedObject private var controller = SimulationController.shared
    @ObservedObject private var store = SimulationStore.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Save These Requests".localized, action: controller.saveSession)
                    .disabled(controller.count == 0 || controller.isBusy)
                    .help("Keep the responses of the run chosen above, so the app can run it again without the server".localized)
                if controller.isBusy { ProgressView().controlSize(.small) }
                Spacer()
                Toggle("Ask the Server for Other Requests".localized, isOn: $controller.asksServer)
                    .help("Off: a request that is not in the session fails".localized)
            }
            .controlSize(.small)
            .font(.snag(.label))
            .toolbarRow()
            Divider()
            if store.sessions.isEmpty {
                EmptyMessage(
                    icon: "play.rectangle.on.rectangle", title: "No saved sessions".localized,
                    detail: "Go through a flow in the app, then save its requests. Snag can then answer them itself, in the same order, so the app runs without the server. Sessions hold responses as they were received, including tokens, and only your user account can read them.".localized)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.sessions) { SessionRow(session: $0, isDisabled: isDisabled) }
                    }
                }
            }
        }
    }
}

private struct SessionRow: View {
    let session: SavedSession.Info
    let isDisabled: Bool
    @ObservedObject private var controller = SimulationController.shared
    @ObservedObject private var store = SimulationStore.shared

    var body: some View {
        let isPlaying = controller.active?.replay?.session.info.id == session.id
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.name).font(.snag(.body, .medium))
                    Text(detail).font(.snag(.label)).foregroundStyle(Color.secondaryLabelColor)
                }
                .lineLimit(1)
                Spacer()
                if isPlaying {
                    Text("Answering the app".localized).font(.snag(.label)).foregroundStyle(Color.statusOrange)
                    Button("Stop".localized, action: controller.stopReplay)
                }
                Button(isPlaying ? "Start Over".localized : "Replay".localized) { controller.replay(session) }
                    .disabled(isDisabled || controller.isBusy)
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contextMenu { Button("Delete".localized, role: .destructive) { controller.delete(session) } }
            Divider()
        }
    }

    private var detail: String {
        var parts = [session.requests == 1 ? "1 request".localized : "%lld requests".localized(with: session.requests),
                     OverviewRepresentation.formatBytes(session.bytes)]
        if session.skipped > 0 { parts.append("%lld left out, without a complete response".localized(with: session.skipped)) }
        return parts.joined(separator: " · ")
    }
}

/// Opens Test Conditions and shows how many apps have one on.
struct SimulationButton: View {
    @ObservedObject private var store = SimulationStore.shared

    var body: some View {
        let count = store.active.count
        HStack(spacing: 0) {
            ToolbarIconButton(
                title: count > 0 ? "Test conditions are on".localized : "Test Conditions".localized,
                icon: count > 0 ? "cloud.bolt.fill" : "cloud.bolt", isOn: count > 0) {
                let isReplaying = store.active.values.contains { $0.replay != nil && $0.badDay == nil }
                SimulationController.shared.open(isReplaying ? .replay : .badDay)
            }
            if count > 0 {
                Text("\(count)")
                    .font(.snag(.label, .medium))
                    .foregroundStyle(Color.snagAccent)
                    .accessibilityHidden(true)
            }
        }
    }
}
