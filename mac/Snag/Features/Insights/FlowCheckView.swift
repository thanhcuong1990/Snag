import SwiftUI

/// Whether the chosen run went well, one row for each thing Snag checked.
struct FlowCheckView: View {
    @ObservedObject private var controller = InsightsController.shared
    let check: FlowCheck?
    let requests: Int

    var body: some View {
        if requests == 0 {
            EmptyMessage(
                icon: "checklist", title: "No requests".localized,
                detail: "Press New Run, use one feature of the app, and Snag says whether anything went wrong.".localized)
        } else if let check {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    headline(check)
                    Divider()
                    ForEach(check.steps, id: \.kind) { FlowStepRow(step: $0) }
                }
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func headline(_ check: FlowCheck) -> some View {
        HStack(spacing: 8) {
            FlowStatusIcon(status: check.passed ? .passed : .failed)
            Text(check.passed ? "Nothing went wrong".localized : check.problems == 1 ? "1 check failed".localized
                : "%d checks failed".localized(with: check.problems))
                .font(.snag(.title, .semibold))
                .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            baselineMenu
            ToolbarMenu(title: "Save as Test".localized) {
                ForEach(FlowTest.Language.allCases, id: \.self) { language in
                    Button(language.title + "…") { InsightsController.shared.saveTest(language) }
                }
            }
            .help("Save this run as a unit test that gets the recorded answers and needs no network".localized)
        }
        .padding(12)
    }

    private var baselineMenu: some View {
        ToolbarMenu(title: controller.baselineURL?.lastPathComponent ?? "Baseline".localized, isActive: controller.baselineURL != nil) {
            Button("Save Run as Baseline…".localized, action: controller.saveBaseline)
            Button("Check Against Baseline…".localized, action: controller.chooseBaseline)
            if let url = controller.baselineURL {
                Divider()
                Button("Show in Finder".localized) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("Stop Checking Against It".localized, action: controller.forgetBaseline)
            }
        }
        .help("Save a good run as a file, and check later runs against it".localized)
    }
}

private struct FlowStatusIcon: View {
    let status: FlowCheck.Status

    var body: some View {
        Image(systemName: icon).foregroundStyle(tint).frame(width: 16).accessibilityLabel(label)
    }

    private var icon: String {
        switch status {
        case .passed: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .note: "info.circle"
        case .skipped: "minus.circle"
        }
    }

    private var tint: Color {
        switch status {
        case .passed: .statusGreen
        case .failed: .statusRed
        case .note: .statusOrange
        case .skipped: .secondaryLabelColor
        }
    }

    private var label: String {
        switch status {
        case .passed: "Passed".localized
        case .failed: "Failed".localized
        case .note: "Worth a look".localized
        case .skipped: "Not checked".localized
        }
    }
}

private struct FlowStepRow: View {
    let step: FlowCheck.Step

    /// Where the step is shown in full.
    private var tab: InsightsController.Tab? {
        switch step.kind {
        case .requests, .traffic: .check
        case .spec: .spec
        case .changes: .changes
        case .tracking: .events
        case .expected, .baseline: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                FlowStatusIcon(status: step.status)
                Text(step.kind.title.localized).font(.snag(.body, .medium)).frame(width: 96, alignment: .leading)
                Text(step.message).foregroundStyle(Color.secondaryLabelColor)
                Spacer(minLength: 8)
                if let tab {
                    Button("Details".localized) { InsightsController.shared.tab = tab }.controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            if !step.lines.isEmpty {
                VStack(spacing: 0) {
                    ForEach(step.lines.indices, id: \.self) { FlowLineRow(line: step.lines[$0]) }
                }
                .padding(.bottom, 6)
            }
            if step.omitted > 0 {
                Text("%d more not shown".localized(with: step.omitted))
                    .foregroundStyle(Color.secondaryLabelColor)
                    .padding(.leading, 36)
                    .padding(.bottom, 6)
            }
            Divider()
        }
        .font(.snag(.label))
    }
}

private struct FlowLineRow: View {
    let line: FlowCheck.Line
    @State private var isHovered = false

    var body: some View {
        if let id = line.requestId {
            text
                .background(isHovered ? Color.secondaryLabelColor.opacity(0.08) : .clear)
                .contentShape(Rectangle())
                .onTapGesture { SnagController.shared.show(requestId: id) }
                .onHover { isHovered = $0 }
                .help("Show the request in Snag".localized)
                .accessibilityAddTraits(.isButton)
        } else {
            text
        }
    }

    private var text: some View {
        Text(line.message)
            .foregroundStyle(line.isNote == true ? Color.secondaryLabelColor : Color.primary)
            .lineLimit(2)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 36)
            .padding(.trailing, 12)
            .padding(.vertical, 3)
    }
}
