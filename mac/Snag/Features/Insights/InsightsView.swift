import SwiftUI

struct InsightsView: View {
    @ObservedObject private var controller = InsightsController.shared
    @ObservedObject private var languageManager = LanguageManager.shared
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            AppRunBar(side: $controller.run, count: controller.count, choosesRun: controller.tab != .changes)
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
            Picker("", selection: $controller.tab) {
                ForEach(InsightsController.Tab.allCases) { Text($0.rawValue.localized).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            SearchField(prompt: prompt, text: $controller.search, focus: $isSearchFocused)
            if controller.tab == .events { SecretsButton() }
            Button("Copy for AI".localized) { controller.copyReport() }
                .help("Copy the list as Markdown, with tokens, passwords and cookies hidden".localized)
                .disabled((controller.tab == .spec && controller.specCheck == nil) || (controller.tab == .flow && (controller.flow == nil || controller.count == 0)))
        }
        .controlSize(.small)
        .font(.snag(.label))
        .toolbarRow()
    }

    private var prompt: String {
        switch controller.tab {
        case .flow, .check: "Only URLs with…".localized
        case .changes, .spec: "Endpoint or field…".localized
        case .events: "Event or property…".localized
        }
    }

    @ViewBuilder
    private var content: some View {
        if controller.run.device == nil {
            EmptyMessage(icon: "iphone", title: "No app yet".localized,
                         detail: "Open an app that uses the Snag SDK, then choose it above.".localized)
        } else {
            switch controller.tab {
            case .flow: FlowCheckView(check: controller.flow, requests: controller.count)
            case .check: TrafficCheckView(check: controller.check)
            case .changes: APIChangesView()
            case .spec: SpecCheckView()
            case .events: AnalyticsEventsView(events: controller.events)
            }
        }
    }
}

// MARK: - Traffic check

private struct TrafficCheckView: View {
    let check: TrafficCheck?

    var body: some View {
        if let check {
            if check.findings.isEmpty {
                EmptyMessage(
                    icon: check.requests == 0 ? "tray" : "checkmark.circle",
                    title: check.requests == 0 ? "No requests".localized : "Nothing to fix was found".localized,
                    detail: check.requests == 0 ? "Use the app, and Snag checks its requests as they arrive.".localized : nil,
                    tint: check.requests == 0 ? .secondaryLabelColor : .statusGreen)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(TrafficCheck.Kind.allCases, id: \.self) { kind in
                            section(kind, check.findings.filter { $0.kind == kind })
                        }
                    }
                }
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func section(_ kind: TrafficCheck.Kind, _ findings: [TrafficCheck.Finding]) -> some View {
        if !findings.isEmpty {
            SectionHeader(title: kind.title.localized, count: findings.count, detail: kind.advice.localized)
            ForEach(findings.indices, id: \.self) { index in
                let finding = findings[index]
                if let endpoint = finding.endpoint {
                    EndpointRow(endpoint: endpoint) {
                        Text(finding.message(\.localized))
                    } action: {
                        if let id = finding.ids.first { SnagController.shared.show(requestId: id) }
                    }
                    .help("Show the request in Snag".localized)
                    .contextMenu { menu(finding) }
                } else {
                    SequenceRow(finding: finding).contextMenu { menu(finding) }
                }
            }
        }
    }

    private func menu(_ finding: TrafficCheck.Finding) -> some View {
        ForEach(finding.ids.indices, id: \.self) { index in
            Button("Show Request %d in Snag".localized(with: index + 1)) { SnagController.shared.show(requestId: finding.ids[index]) }
        }
    }
}

/// Requests that ran one after another.
private struct SequenceRow: View {
    let finding: TrafficCheck.Finding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(finding.message(\.localized))
                .font(.snag(.label))
                .foregroundStyle(Color.secondaryLabelColor)
                .padding(.horizontal, 12)
                .padding(.top, 6)
            ForEach((finding.path ?? []).indices, id: \.self) { index in
                if let endpoint = finding.path?[index] {
                    EndpointRow(endpoint: endpoint) {
                        Text("\(index + 1)")
                    } action: {
                        SnagController.shared.show(requestId: finding.ids[index])
                    }
                    .help("Show the request in Snag".localized)
                }
            }
        }
    }
}

// MARK: - API changes

private struct APIChangesView: View {
    @ObservedObject private var watcher = APIChangeWatcher.shared
    @ObservedObject private var controller = InsightsController.shared

    private struct Group: Identifiable {
        let endpoint: RunComparison.Endpoint
        var changes: [APIChange]
        var id: RunComparison.Endpoint { endpoint }
    }

    private var groups: [Group] {
        var groups: [Group] = []
        for change in controller.shownChanges {
            if let index = groups.firstIndex(where: { $0.endpoint == change.endpoint }) {
                groups[index].changes.append(change)
            } else {
                groups.append(Group(endpoint: change.endpoint, changes: [change]))
            }
        }
        return groups
    }

    var body: some View {
        VStack(spacing: 0) {
            if let problem = watcher.problem { NoticeBar(kind: .failure, text: problem) }
            list
            Divider()
            footer
        }
        .onAppear(perform: watcher.markSeen)
        .onChange(of: watcher.unseen) { watcher.markSeen() }
    }

    @ViewBuilder
    private var list: some View {
        let groups = groups
        if groups.isEmpty {
            EmptyMessage(
                icon: "curlybraces",
                title: watcher.isOn ? "No API changes".localized : "Snag is not watching for API changes".localized,
                detail: "Snag learns which fields each endpoint returns as you use the app, and lists the ones that later change type, turn null or go missing.".localized)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        SectionHeader(title: "\(group.endpoint.method) \(group.endpoint.title)", count: group.changes.count, detail: group.endpoint.server)
                        ForEach(group.changes) { APIChangeRow(change: $0) }
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Toggle("Watch for API Changes".localized, isOn: $watcher.isOn)
            Text("Snag keeps field names and types on this Mac, not values.".localized).foregroundStyle(Color.secondaryLabelColor)
            Spacer()
            Button("Clear List".localized, action: watcher.clear).disabled(watcher.changes.isEmpty)
            Button("Learn Again".localized, action: watcher.forgetAll)
                .help("Forget what the endpoints returned so far and start over".localized)
        }
        .controlSize(.small)
        .font(.snag(.label))
        .toolbarRow()
    }
}

private struct APIChangeRow: View {
    let change: APIChange
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: change.kind.canBreak ? "exclamationmark.triangle.fill" : "plus.circle")
                    .foregroundStyle(change.kind.canBreak ? Color.statusOrange : Color.secondaryLabelColor)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(change.path)
                    .font(.snag(.body).monospaced())
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 8)
                Text(change.message(\.localized))
                Text(change.time.formatted(date: .abbreviated, time: .shortened))
                    .foregroundStyle(Color.secondaryLabelColor)
                    .monospacedDigit()
            }
            .font(.snag(.label))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isHovered ? Color.secondaryLabelColor.opacity(0.08) : .clear)
            .contentShape(Rectangle())
            .onTapGesture { SnagController.shared.show(requestId: change.requestId) }
            .onHover { isHovered = $0 }
            .help("Show the request in Snag".localized)
            .accessibilityAddTraits(.isButton)
            Divider()
        }
    }
}

// MARK: - Analytics

private struct AnalyticsEventsView: View {
    let events: [AnalyticsEvent]?
    @State private var expanded = Set<String>()

    var body: some View {
        if let events {
            if events.isEmpty {
                EmptyMessage(
                    icon: "chart.bar",
                    title: "No analytics events".localized,
                    detail: "Snag reads events the app sends as JSON, such as to Amplitude, Segment, Mixpanel or your own server. Events in a private format, such as Firebase's, cannot be read.".localized)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        SectionHeader(title: "Newest First".localized, count: events.count)
                        ForEach(events) { event in
                            AnalyticsEventRow(event: event, isExpanded: expanded.contains(event.id)) {
                                if expanded.remove(event.id) == nil { expanded.insert(event.id) }
                            }
                        }
                    }
                }
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct AnalyticsEventRow: View {
    let event: AnalyticsEvent
    let isExpanded: Bool
    let toggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded { details }
            Divider()
        }
        .contextMenu {
            Button("Show Request in Snag".localized) { SnagController.shared.show(requestId: event.requestId) }
            Button("Copy Event Name".localized) { Pasteboard.copy(event.name) }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.snag(.caption, .semibold))
                .foregroundStyle(Color.secondaryLabelColor)
                .frame(width: 10)
            Text(event.time.formatted(date: .omitted, time: .standard))
                .foregroundStyle(Color.secondaryLabelColor)
                .monospacedDigit()
                .frame(width: 76, alignment: .leading)
            Text(event.name)
                .font(.snag(.body, .medium))
                .layoutPriority(1)
            Text(preview)
                .foregroundStyle(Color.secondaryLabelColor)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            if event.isRepeat { Text("Sent twice".localized).foregroundStyle(Color.statusOrange) }
            if event.failed { Text("Not delivered".localized).foregroundStyle(Color.statusRed) }
            Text(event.service).foregroundStyle(Color.secondaryLabelColor)
        }
        .font(.snag(.label))
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isHovered ? Color.secondaryLabelColor.opacity(0.08) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(.isButton)
    }

    private var preview: String {
        isExpanded ? "" : event.properties.prefix(6).map { "\($0.name): \($0.value.prefix(60))" }.joined(separator: "  ")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            if event.properties.isEmpty {
                Text("No properties".localized).foregroundStyle(Color.secondaryLabelColor)
            }
            ForEach(event.properties, id: \.name) { property in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(property.name)
                        .foregroundStyle(Color.secondaryLabelColor)
                        .frame(width: 220, alignment: .leading)
                    Text(property.value)
                        .font(.snag(.label).monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .textSelection(.enabled)
            }
            Button("Show Request in Snag".localized) { SnagController.shared.show(requestId: event.requestId) }
                .controlSize(.small)
                .padding(.top, 2)
        }
        .font(.snag(.label))
        .padding(.leading, 30)
        .padding(.trailing, 12)
        .padding(.bottom, 8)
    }
}
