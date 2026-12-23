import SwiftUI

struct RunComparisonView: View {
    @ObservedObject private var controller = RunComparisonController.shared
    @ObservedObject private var secrets = SecretVisibility.shared
    @ObservedObject private var languageManager = LanguageManager.shared
    @FocusState private var isFilterFocused: Bool
    @State private var collapsed = Set<String>()

    var body: some View {
        VStack(spacing: 0) {
            AppRunBar(name: "A", side: $controller.a, count: controller.countA)
            AppRunBar(name: "B", side: $controller.b, count: controller.countB)
            toolbar
            Divider()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.packetListAndDetailBackgroundColor)
        .tint(.snagAccent)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Picker("", selection: $controller.subject) {
                ForEach(RunComparisonController.Subject.allCases) { Text($0.rawValue.localized).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            SearchField(prompt: "Only URLs with…".localized, text: Binding(
                get: { controller.filter.url ?? "" },
                set: { controller.filter.url = $0.isEmpty ? nil : $0 }), focus: $isFilterFocused)
            if controller.subject == .requests {
                Toggle("API Only".localized, isOn: $controller.filter.apiOnly)
                    .help("Leave out images, video, scripts, styles and fonts".localized)
            }
            Toggle("Changing Values".localized, isOn: $controller.showsIgnored)
                .help("Also show values that change on every run, such as times, tokens and random IDs".localized)
            SecretsButton()
            Button("Swap A and B".localized) { controller.swap() }
            Button("Copy for AI".localized) { controller.copyReport() }
                .help("Copy the differences as Markdown, with tokens, passwords and cookies hidden".localized)
                .disabled(controller.countA == 0 || controller.countB == 0)
        }
        .controlSize(.small)
        .font(.snag(.label))
        .fixedSize(horizontal: false, vertical: true)
        .toolbarRow()
    }

    // MARK: - Result

    @ViewBuilder
    private var content: some View {
        if controller.countA == 0 || controller.countB == 0 {
            EmptyMessage(
                icon: "arrow.left.arrow.right",
                title: emptyTitle,
                detail: "Choose an app and one of its runs for A and for B. To start clean, press New Run, then do the same steps in each app.".localized)
        } else if controller.subject == .events {
            if let events = controller.events {
                EventComparisonView(result: events, count: controller.eventCount)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if let result = controller.result {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    summary(result)
                    tallies("Only in A".localized, result.onlyInA)
                    tallies("Only in B".localized, result.onlyInB)
                    tallies("Called a Different Number of Times".localized, result.differentCounts)
                    repeated(result.repeated)
                    changed(result.changed)
                }
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyTitle: String {
        if controller.countA == 0, controller.countB == 0 { return "No requests in either run".localized }
        return controller.countA == 0 ? "No requests in run A".localized : "No requests in run B".localized
    }

    private func summary(_ result: RunComparison) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(result.isIdentical ? "Both runs sent the same requests".localized : headline(result))
                .font(.snag(.title, .semibold))
            Text(details(result))
                .font(.snag(.label))
                .foregroundStyle(Color.secondaryLabelColor)
        }
        .padding(12)
    }

    private func headline(_ result: RunComparison) -> String {
        let calls = result.onlyInA.count + result.onlyInB.count + result.differentCounts.count
        let fields = result.repeated.count + result.changed.reduce(0) { $0 + $1.differences.count + $1.omitted }
        return [
            calls == 0 ? nil : calls == 1 ? "1 endpoint called differently".localized
                : "%d endpoints called differently".localized(with: calls),
            fields == 0 ? nil : fields == 1 ? "1 difference in what was sent".localized
                : "%d differences in what was sent".localized(with: fields),
        ].compactMap { $0 }.joined(separator: ", ")
    }

    private func details(_ result: RunComparison) -> String {
        var parts = [result.matching == 1 ? "1 request matches".localized
            : "%d requests match".localized(with: result.matching)]
        if result.ignored > 0 {
            parts.append(result.ignored == 1 ? "1 changing value left out".localized
                : "%d changing values left out".localized(with: result.ignored))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func tallies(_ title: String, _ rows: [RunComparison.Tally]) -> some View {
        if !rows.isEmpty {
            SectionHeader(title: title, count: rows.count)
            ForEach(rows, id: \.endpoint) { row in
                EndpointRow(endpoint: row.endpoint) {
                    Text(times(row))
                } action: {
                    if let id = row.a.first ?? row.b.first { SnagController.shared.show(requestId: id) }
                }
                .help("Show the request in Snag".localized)
                .contextMenu {
                    if let id = row.a.first { Button("Show A in Snag".localized) { SnagController.shared.show(requestId: id) } }
                    if let id = row.b.first { Button("Show B in Snag".localized) { SnagController.shared.show(requestId: id) } }
                }
            }
        }
    }

    private func times(_ row: RunComparison.Tally) -> String {
        if row.a.isEmpty || row.b.isEmpty {
            let count = "\(max(row.a.count, row.b.count))×"
            guard let other = row.otherVersion else { return count }
            return "%@ calls %@".localized(with: row.a.isEmpty ? "A" : "B", other) + ", " + count
        }
        return "A \(row.a.count)×, B \(row.b.count)×"
    }

    @ViewBuilder
    private func repeated(_ rows: [RunComparison.Repeated]) -> some View {
        if !rows.isEmpty {
            SectionHeader(title: "Different in Several Requests".localized, count: rows.count)
            ForEach(rows.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 0) {
                    RunDifference(item: rows[index].item, note: "%d requests".localized(with: rows[index].calls))
                    Divider()
                }
            }
        }
    }

    @ViewBuilder
    private func changed(_ rows: [RunComparison.Pair]) -> some View {
        if !rows.isEmpty {
            SectionHeader(title: "Sent Differently".localized, count: rows.count)
            ForEach(rows, id: \.a) { pair in
                let isExpanded = !collapsed.contains(pair.a)
                let count = pair.differences.count + pair.omitted
                EndpointRow(endpoint: pair.endpoint, isExpanded: isExpanded) {
                    Text(count == 1 ? "1 difference".localized : "%d differences".localized(with: count))
                    Button("Compare".localized) { compare(pair) }
                        .controlSize(.small)
                        .help("Compare the two requests in full, responses included".localized)
                } action: {
                    if isExpanded { collapsed.insert(pair.a) } else { collapsed.remove(pair.a) }
                }
                if isExpanded {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(pair.differences.indices, id: \.self) { RunDifference(item: pair.differences[$0]) }
                        if pair.omitted > 0 {
                            Text("%d more not shown".localized(with: pair.omitted))
                                .font(.snag(.label))
                                .foregroundStyle(Color.secondaryLabelColor)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        }
                        Divider()
                    }
                    .padding(.leading, 16)
                }
            }
        }
    }

    // MARK: - Actions

    private func compare(_ pair: RunComparison.Pair) {
        guard let a = SnagController.shared.packet(id: pair.a), let b = SnagController.shared.packet(id: pair.b) else {
            NSAlert(error: SnagController.RevealError.notFound(pair.a)).runModal()
            return
        }
        ComparisonController.shared.compare(a, b)
    }
}

private struct RunDifference: View {
    let item: RunComparison.Item
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(item.part.title.localized)
                if let note {
                    Spacer()
                    Text(note)
                }
            }
            .font(.snag(.label))
            .foregroundStyle(Color.secondaryLabelColor)
            .padding(.horizontal, 12)
            .padding(.top, 6)
            DifferenceRow(difference: item.difference)
                .padding(.top, -4)
        }
    }
}
