import SwiftUI

struct BreakView: View {
    @ObservedObject private var controller = BreakController.shared
    @ObservedObject private var run = BreakRun.shared
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(spacing: 0) {
            if let source = controller.showsResults ? run.source : controller.source { header(source) }
            if let problem = controller.problem { NoticeBar(kind: .failure, text: problem) }
            if controller.showsResults {
                BreakStatus()
                Divider()
                list(run.cases)
            } else if controller.source != nil {
                options
                Divider()
                if let planned = controller.planned {
                    list(Array(planned.prefix(BreakRun.defaultLimit)))
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                EmptyMessage(
                    icon: "hammer", title: "Choose a request first".localized,
                    detail: "Right-click a request with a JSON response and choose Break My App. Each time the app asks for it again, Snag changes one field of the real response and looks whether the app keeps running.".localized)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.packetListAndDetailBackgroundColor)
        .tint(.snagAccent)
    }

    private func header(_ source: BreakRun.Source) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(source.endpoint.method).font(.snag(.body, .semibold))
                Text(source.endpoint.title).font(.snag(.body).monospaced()).lineLimit(1).truncationMode(.middle).help(source.rule.url)
                Spacer()
                Text(source.rule.target.title).font(.snag(.label)).foregroundStyle(Color.secondaryLabelColor).lineLimit(1)
            }
            .toolbarRow()
            Divider()
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ForEach(BreakCase.Change.allCases, id: \.self) { change in
                    Toggle(change.title.localized, isOn: Binding(
                        get: { controller.changes.contains(change) },
                        set: { if $0 { controller.changes.insert(change) } else { controller.changes.remove(change) } }))
                }
            }
            HStack(spacing: 8) {
                TextField("", text: $controller.field, prompt: Text("Only fields with this text".localized))
                    .frame(maxWidth: 220)
                    .accessibilityLabel("Only fields with this text".localized)
                Stepper("Watch the app for %d s".localized(with: controller.settleSeconds), value: $controller.settleSeconds, in: BreakRun.settleRange)
                    .help("How long the app has to keep running after it got a changed response".localized)
                Spacer()
                Button("Start".localized, action: controller.start)
                    .buttonStyle(.borderedProminent)
                    .disabled(controller.planned?.isEmpty != false)
            }
        }
        .controlSize(.small)
        .font(.snag(.label))
        .padding(12)
    }

    @ViewBuilder
    private func list(_ cases: [BreakCase]) -> some View {
        if cases.isEmpty {
            EmptyMessage(icon: "tray", title: "Nothing to change".localized,
                         detail: "No field of this response fits the kinds of change you chose.".localized)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(cases) { item in
                            BreakRow(item: item, result: controller.showsResults ? run.results[item.id] : nil,
                                     isCurrent: controller.showsResults && run.isOn && run.current == item.id)
                            .id(item.id)
                        }
                    }
                }
                .onChange(of: run.current) { _, current in if controller.showsResults { proxy.scrollTo(current) } }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(footerText).foregroundStyle(Color.secondaryLabelColor).monospacedDigit()
            Spacer()
            if controller.showsResults {
                if !run.isOn { Button("New Run".localized, action: controller.startOver) }
                Button("Copy for AI".localized) { Pasteboard.copy(run.markdown) }
                    .disabled(run.results.isEmpty)
                    .help("Copy the problems this run found".localized)
            }
        }
        .controlSize(.small)
        .font(.snag(.label))
        .toolbarRow()
    }

    private var footerText: String {
        guard controller.showsResults else {
            let count = controller.planned?.count ?? 0
            return count > BreakRun.defaultLimit
                ? "The first %1$d of %2$d changes. Filter by field to try the others.".localized(with: BreakRun.defaultLimit, count)
                : "The app gets the server's responses again when the run ends, or when Snag quits.".localized
        }
        return "%1$d of %2$d tried, %3$d with a problem".localized(with: run.results.count, run.cases.count, run.problems.count)
    }
}

/// What the run waits for, and what can be done about it.
private struct BreakStatus: View {
    @ObservedObject private var controller = BreakController.shared
    @ObservedObject private var run = BreakRun.shared

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.snag(.title, .semibold))
                Text(detail).font(.snag(.label)).foregroundStyle(run.phase == .reopen ? Color.statusOrange : Color.secondaryLabelColor)
            }
            Spacer()
            if run.phase == .watching { ProgressView().controlSize(.small) }
            Button("Looks Wrong…".localized, action: controller.markWrong)
                .disabled(run.phase != .watching && run.results.isEmpty)
                .help("Note a problem you see in the app with this change".localized)
            if run.isOn {
                Button("Skip".localized, action: run.skip).disabled(run.phase == .reopen)
                Button("Stop".localized, action: run.stop)
            }
        }
        .padding(12)
    }

    private var title: String {
        switch run.phase {
        case .waiting: "Load it in the app again".localized
        case .watching: "Watching the app".localized
        case .reopen: "Open the app again".localized
        case .idle, .finished, .ended:
            run.problems.isEmpty ? "No problems found".localized : "The app has problems with %d changes".localized(with: run.problems.count)
        }
    }

    private var detail: String {
        switch run.phase {
        case .waiting: "Each time the app asks for this endpoint, it gets the next change.".localized
        case .watching: "It got the change. Look at its screen too.".localized
        case .reopen: "It is not connected. The run goes on once it is back.".localized
        case .finished: "Every change was tried or skipped.".localized
        case .idle, .ended: "The run was stopped before the end.".localized
        }
    }
}

private struct BreakRow: View {
    let item: BreakCase
    let result: BreakRun.Result?
    let isCurrent: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(tint).frame(width: 16).accessibilityHidden(true)
                Text(item.message(\.localized)).font(.snag(.body)).lineLimit(1).truncationMode(.middle).help(item.path)
                Spacer(minLength: 8)
                if let result {
                    if result.requests > 1 {
                        Text("asked %d times".localized(with: result.requests)).foregroundStyle(Color.secondaryLabelColor)
                    }
                    Text(result.note ?? result.outcome.sentence.localized)
                        .foregroundStyle(result.outcome.isProblem ? tint : Color.secondaryLabelColor)
                        .lineLimit(1)
                        .help(result.note ?? "")
                }
            }
            .font(.snag(.label))
            .monospacedDigit()
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isCurrent ? Color.snagAccent.opacity(0.12) : .clear)
            .contentShape(Rectangle())
            .contextMenu {
                if let id = result?.requestId { Button("Show Request".localized) { SnagController.shared.show(requestId: id) } }
                Button("Copy Path".localized) { Pasteboard.copy(item.path) }
            }
            Divider()
        }
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch result?.outcome {
        case nil: isCurrent ? "arrow.right.circle.fill" : "circle.dotted"
        case .survived: "checkmark.circle"
        case .stopped, .crashed: "xmark.octagon.fill"
        case .wrong: "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch result?.outcome {
        case nil: isCurrent ? .snagAccent : .secondaryLabelColor
        case .survived: .statusGreen
        case .stopped, .crashed: .statusRed
        case .wrong: .statusOrange
        }
    }
}
