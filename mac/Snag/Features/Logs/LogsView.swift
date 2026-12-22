import SwiftUI

struct LogsView: View {
    @StateObject var viewModel: LogsViewModel
    @ObservedObject private var languageManager = LanguageManager.shared
    @ObservedObject private var controller = SnagController.shared
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if viewModel.items.isEmpty {
                emptyMessage
            } else {
                header
                list
            }
        }
        .background(Color.packetListAndDetailBackgroundColor)
        .tint(.snagAccent)
        .onAppear { viewModel.resume() }
        .onReceive(NotificationCenter.default.publisher(for: .focusPacketSearch)) { _ in
            isSearchFocused = true
        }
    }

    private var toolbar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SearchField(prompt: "Search logs…".localized, text: $viewModel.filterTerm, focus: $isSearchFocused)
                ToolbarMenu(title: viewModel.selectedTag ?? "All Tags".localized, isActive: viewModel.selectedTag != nil) {
                    Picker("Tag".localized, selection: $viewModel.selectedTag) {
                        Text("All Tags".localized).tag(String?.none)
                        Divider()
                        ForEach(viewModel.tags, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .help("Show one tag".localized)
            }
            .toolbarRow()

            HStack(spacing: 2) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(LogsViewModel.LogFilterLevel.allCases, id: \.self, content: levelButton)
                    }
                }
                ToolbarIconButton(
                    title: viewModel.isPaused ? "Resume".localized : "Pause".localized,
                    icon: viewModel.isPaused ? "play.fill" : "pause.fill", isOn: viewModel.isPaused,
                    action: viewModel.togglePause)
                SecretsButton()
                ToolbarIconButton(title: "Clear Logs (⌘K)".localized, icon: "trash", action: viewModel.clearLogs)
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(viewModel.totalCount == 0)
            }
            .toolbarRow()
        }
        .overlay(alignment: .bottom) { Color.separator.frame(height: 1) }
    }

    private func levelButton(_ level: LogsViewModel.LogFilterLevel) -> some View {
        FilterButton(
            title: level.localizedName, count: viewModel.levelCounts[level, default: 0],
            isSelected: viewModel.selectedLogLevel == level,
            tint: level == .error ? .statusRed : level == .warning ? .statusOrange : .snagAccent) {
            viewModel.selectedLogLevel = level
        }
    }

    private var header: some View {
        HStack(spacing: LogColumns.spacing) {
            Text("Time".localized).frame(width: LogColumns.time, alignment: .leading)
            Text("Level".localized).frame(width: LogColumns.level, alignment: .leading)
            Text("Tag".localized).frame(width: LogColumns.tag, alignment: .leading)
            Text("Message".localized)
        }
        .padding(.horizontal, LogColumns.horizontalPadding)
        .columnHeader()
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(viewModel.items) { log in
                        MaskedLogRow(log: log).id(log.id)
                    }
                    let matching = viewModel.levelCounts[viewModel.selectedLogLevel, default: 0]
                    if matching > viewModel.items.count {
                        Text("Showing the newest %d of %d logs".localized(with: viewModel.items.count, matching))
                            .font(.snag(.label))
                            .foregroundStyle(Color.secondaryLabelColor)
                            .padding(12)
                    }
                }
            }
            .onChange(of: viewModel.items) { _, items in
                guard !viewModel.isPaused, let newest = items.first else { return }
                proxy.scrollTo(newest.id, anchor: .top)
            }
        }
    }

    @ViewBuilder
    private var emptyMessage: some View {
        if viewModel.totalCount > 0 {
            EmptyMessage(icon: "line.3.horizontal.decrease", title: "No matching logs".localized) {
                Button("Clear Filters".localized, action: viewModel.clearFilters)
            }
        } else if let device = controller.selectedProjectController?.selectedDeviceController {
            WaitingForDeviceView(device: device, what: "No logs yet".localized,
                                 detail: "Logs appear here as the app writes them.".localized)
        } else if controller.projectControllers.isEmpty {
            SetupGuideView()
        } else {
            EmptyMessage(icon: "text.alignleft", title: "No app selected".localized,
                         detail: "Select a device in the sidebar to see its logs.".localized)
        }
    }
}

private enum LogColumns {
    static let time: CGFloat = 86
    static let level: CGFloat = 50
    static let tag: CGFloat = 110
    static let spacing: CGFloat = 10
    static let horizontalPadding: CGFloat = 12
}

/// Masks a log's message once per change, apart from the row's hover and expansion updates.
private struct MaskedLogRow: View {
    let log: SnagLog
    @ObservedObject private var secrets = SecretVisibility.shared

    init(log: SnagLog) {
        self.log = log
    }

    var body: some View {
        LogRowView(log: log, message: secrets.text(log.message).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// One line. A click shows the whole message.
private struct LogRowView: View {
    let log: SnagLog
    let message: String
    @State private var isExpanded = false
    @State private var isHovered = false

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private var isError: Bool { LogsViewModel.LogFilterLevel.error.includes(log.level) }
    private var isWarning: Bool { LogsViewModel.LogFilterLevel.warning.includes(log.level) }

    private var tint: Color {
        isError ? .statusRed : isWarning ? .statusOrange : .secondaryLabelColor
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: LogColumns.spacing) {
            Text(Self.timeFormatter.string(from: log.timestamp))
                .monospacedDigit()
                .frame(width: LogColumns.time, alignment: .leading)
            Text(log.level.capitalized)
                .fontWeight(isError || isWarning ? .semibold : .regular)
                .foregroundStyle(tint)
                .frame(width: LogColumns.level, alignment: .leading)
            Text(log.tag ?? "")
                .truncationMode(.middle)
                .frame(width: LogColumns.tag, alignment: .leading)
                .help(log.tag ?? "")
            messageText
        }
        .font(.snag(.label))
        .foregroundStyle(Color.secondaryLabelColor)
        .lineLimit(1)
        .padding(.horizontal, LogColumns.horizontalPadding)
        .padding(.vertical, 5)
        .background(fill)
        .overlay(alignment: .bottom) { Color.separator.opacity(0.7).frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture { isExpanded.toggle() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isExpanded.toggle() }
        .contextMenu {
            Button("Copy Message".localized) { Pasteboard.copy(message) }
        }
    }

    @ViewBuilder
    private var messageText: some View {
        let text = Text(isExpanded ? message : String(message.prefix(400)).replacing("\n", with: " "))
            .font(.snag(.label).monospaced())
            .foregroundStyle(Color.labelColor)
            .lineLimit(isExpanded ? nil : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        // Selectable text takes the clicks that open a row, so only an open row has it.
        if isExpanded { text.textSelection(.enabled) } else { text }
    }

    private var fill: Color {
        if isError { return .statusRed.opacity(isHovered ? 0.14 : 0.08) }
        return isHovered ? .secondaryLabelColor.opacity(0.08) : .clear
    }
}
