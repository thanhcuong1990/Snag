import SwiftUI

struct ComparisonWindowView: View {
    @ObservedObject private var controller = ComparisonController.shared

    var body: some View {
        if let pair = controller.pair {
            ComparisonView(a: pair.a, b: pair.b).tint(.snagAccent)
        }
    }
}

private struct ComparisonView: View {
    @ObservedObject var a: SnagPacket
    @ObservedObject var b: SnagPacket
    @ObservedObject private var secrets = SecretVisibility.shared
    @State private var result: RequestComparison?
    @State private var timing: TimingComparison?

    /// What the shown result depends on; a new value recomputes it.
    private struct Input: Equatable {
        let a: ObjectIdentifier?
        let b: ObjectIdentifier?
        let rules: SecretRules?
    }

    private var input: Input {
        Input(a: a.requestInfo.map(ObjectIdentifier.init), b: b.requestInfo.map(ObjectIdentifier.init),
              rules: secrets.isRevealed ? nil : secrets.rules)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(alignment: .top, spacing: 0) {
                header("A", packet: a)
                Divider()
                header("B", packet: b)
            }
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.packetListAndDetailBackgroundColor)
        .task(id: input) {
            guard let left = a.requestInfo, let right = b.requestInfo else { return }
            let rules = input.rules
            let computed = await Task.detached(priority: .userInitiated) {
                RequestComparison(a: left, b: right, rules: rules)
            }.value
            if !Task.isCancelled {
                result = computed
                timing = TimingComparison(a: left, b: right)
            }
        }
    }

    // MARK: - Parts

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text(summaryText)
                .font(.snag(.body, .medium))
            Spacer()
            Button(secrets.isRevealed ? "Hide Secrets".localized : "Show Secrets".localized) {
                secrets.isRevealed.toggle()
            }
            Button("Swap A and B".localized) { ComparisonController.shared.swap() }
            Button("Copy for AI".localized) { copyReport() }
                .help("Copy the differences as Markdown, with tokens, passwords and cookies hidden".localized)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var summaryText: String {
        guard let result else { return "Comparing…".localized }
        if result.isIdentical { return "The two requests are identical".localized }
        let count = result.sections.reduce(0) { $0 + $1.differences.count + $1.omitted }
        return count == 1 ? "1 difference".localized : "%d differences".localized(with: count)
    }

    private func header(_ name: String, packet: SnagPacket) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let side = packet.comparisonSide(rules: secrets.isRevealed ? nil : secrets.rules, now: context.date)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(name).font(.snag(.label, .semibold))
                    Text(side.method).foregroundStyle(Color.method(side.method))
                    Text(side.status).foregroundStyle(Color.status(side.status))
                    if let duration = side.durationMs { Text(OverviewRepresentation.formatDuration(Double(duration))) }
                    if let source = side.source { Text(source).foregroundStyle(Color.secondaryLabelColor) }
                }
                .lineLimit(1)
                Text(side.url)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .help(side.url)
            }
            .font(.snag(.label))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var content: some View {
        if let result {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(result.sections.filter { $0.state != .absent }, id: \.part.rawValue) { section in
                        sectionHeader(section)
                        ForEach(rows(of: section)) { row in
                            VStack(spacing: 0) {
                                DifferenceRow(difference: row.difference)
                                Divider()
                            }
                        }
                        if section.omitted > 0 {
                            Text("%d more not shown".localized(with: section.omitted))
                                .font(.snag(.label))
                                .foregroundStyle(Color.secondaryLabelColor)
                                .padding(12)
                        }
                    }
                    if let timing { TimingComparisonView(timing: timing) }
                }
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Ids are unique across sections, which the shared lazy stack needs.
    private struct Row: Identifiable {
        let id: String
        let difference: RequestComparison.Difference
    }

    private func rows(of section: RequestComparison.Section) -> [Row] {
        section.differences.enumerated().map { Row(id: "\(section.part.rawValue)-\($0.offset)", difference: $0.element) }
    }

    private func sectionHeader(_ section: RequestComparison.Section) -> some View {
        ComparisonSectionHeader(
            title: section.part.title.localized,
            note: section.state == .same ? "Same".localized : "\(section.differences.count + section.omitted)")
    }

    private func copyReport() {
        guard let left = a.requestInfo, let right = b.requestInfo else { return }
        let rules = secrets.rules
        let now = Date()
        Pasteboard.copy(RequestComparison(a: left, b: right, rules: rules).markdown(
            a: a.comparisonSide(rules: rules, now: now), b: b.comparisonSide(rules: rules, now: now),
            timing: TimingComparison(a: left, b: right)))
    }
}

struct ComparisonSectionHeader: View {
    let title: String
    let note: String

    var body: some View {
        HStack {
            Text(title).font(.snag(.label, .semibold))
            Spacer()
            Text(note)
                .font(.snag(.label))
                .foregroundStyle(Color.secondaryLabelColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.controlBackgroundColor)
    }
}

struct DifferenceRow: View {
    let difference: RequestComparison.Difference

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(difference.path)
                    .font(.snag(.label, .medium))
                    .textSelection(.enabled)
                if difference.isHidden {
                    Text("Different values, hidden".localized)
                        .font(.snag(.label))
                }
            }
            .foregroundStyle(Color.secondaryLabelColor)
            HStack(alignment: .top, spacing: 8) {
                value(difference.a, missing: difference.kind == .onlyInB, tint: .statusRed)
                value(difference.b, missing: difference.kind == .onlyInA, tint: .statusGreen)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contextMenu {
            Button("Copy Path".localized) { Pasteboard.copy(difference.path) }
            if let a = difference.a { Button("Copy A".localized) { Pasteboard.copy(a) } }
            if let b = difference.b { Button("Copy B".localized) { Pasteboard.copy(b) } }
        }
    }

    private func value(_ text: String?, missing: Bool, tint: Color) -> some View {
        Text(missing ? "Not present".localized : (text?.isEmpty == false ? text ?? "" : "(empty)".localized))
            .font(missing ? .snag(.label) : .snag(.label).monospaced())
            .foregroundStyle(missing ? Color.secondaryLabelColor : Color.labelColor)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
            .background(missing ? Color.clear : tint.opacity(0.12))
            .clipShape(.rect(cornerRadius: Radius.badge))
    }
}
