import SwiftUI

/// Where the responses of the chosen app differ from the chosen OpenAPI spec.
struct SpecCheckView: View {
    @ObservedObject private var controller = InsightsController.shared

    private struct Group: Identifiable {
        let endpoint: RunComparison.Endpoint
        var findings: [SpecCheck.Finding]
        var id: RunComparison.Endpoint { endpoint }
    }

    private var groups: [Group] {
        controller.shownSpecFindings.reduce(into: []) { groups, finding in
            if groups.last?.endpoint == finding.endpoint {
                groups[groups.count - 1].findings.append(finding)
            } else {
                groups.append(Group(endpoint: finding.endpoint, findings: [finding]))
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let problem = controller.specProblem { NoticeBar(kind: .failure, text: problem) }
            content
            if controller.specURL != nil {
                Divider()
                footer
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if controller.specURL == nil {
            EmptyMessage(
                icon: "doc.text.magnifyingglass", title: "No API spec yet".localized,
                detail: "Choose your server's OpenAPI file, and Snag lists the responses that differ from it. Without one, Snag can draft it from the app's requests.".localized) {
                    HStack(spacing: 8) {
                        Button("Choose Spec…".localized, action: controller.chooseSpec)
                        Button("Draft Spec…".localized, action: controller.draftSpec)
                            .disabled(controller.count == 0 || controller.isDrafting)
                    }
                }
        } else if let check = controller.specCheck {
            let groups = groups
            if !groups.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups) { group in
                            SectionHeader(title: "\(group.endpoint.method) \(group.endpoint.title)", count: group.findings.count, detail: group.endpoint.server)
                            ForEach(group.findings, id: \.mismatch) { SpecFindingRow(finding: $0) }
                        }
                    }
                }
            } else if !check.findings.isEmpty, !controller.search.isEmpty {
                EmptyMessage(icon: "magnifyingglass", title: "No matches".localized)
            } else if check.checked == 0, check.findings.isEmpty {
                EmptyMessage(
                    icon: "tray", title: "Nothing to check yet".localized,
                    detail: "Snag has no JSON response from a server and endpoint in this spec.".localized)
            } else {
                EmptyMessage(icon: "checkmark.circle", title: "Every checked response fits the spec".localized, tint: .statusGreen)
            }
        } else if controller.specProblem != nil {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let url = controller.specURL {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).help(url.path)
            }
            if let check = controller.specCheck {
                Text("%1$d of %2$d responses checked".localized(with: check.checked, check.requests))
                    .foregroundStyle(Color.secondaryLabelColor)
                    .monospacedDigit()
                    .help("Responses that are not JSON, or whose status or body the spec does not describe, are not checked.".localized)
            }
            Spacer()
            if let extra = controller.specCheck?.extraFields, extra > 0 {
                Toggle("Show %d Extra Fields".localized(with: extra), isOn: $controller.showsExtraFields)
                    .help("Fields the server sends and the spec does not have. They seldom break an app.".localized)
            }
            if controller.specCheck?.findings.contains(where: { $0.mismatch.kind == .endpoint }) == true {
                Button("Draft Missing Endpoints…".localized, action: controller.draftSpec)
                    .disabled(controller.isDrafting)
                    .help("Write the endpoints the spec does not have to a new file, from the app's requests.".localized)
            }
            Button("Stop Using".localized, action: controller.forgetSpec)
                .help("Check against no spec. The file stays where it is.".localized)
            Button("Choose Spec…".localized, action: controller.chooseSpec)
        }
        .controlSize(.small)
        .font(.snag(.label))
        .toolbarRow()
    }
}

private struct SpecFindingRow: View {
    let finding: SpecCheck.Finding
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: finding.mismatch.kind.canBreak ? "exclamationmark.triangle.fill" : "plus.circle")
                    .foregroundStyle(finding.mismatch.kind.canBreak ? Color.statusOrange : Color.secondaryLabelColor)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(finding.mismatch.place(\.localized))
                    .font(.snag(.body).monospaced())
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(finding.mismatch.schema.map { "In schema %@".localized(with: $0) } ?? "")
                Spacer(minLength: 8)
                Text(finding.mismatch.message(\.localized))
                    .lineLimit(1)
                    .help(finding.mismatch.message(\.localized))
                Text("\(finding.count)×")
                    .foregroundStyle(Color.secondaryLabelColor)
                    .monospacedDigit()
            }
            .font(.snag(.label))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isHovered ? Color.secondaryLabelColor.opacity(0.08) : .clear)
            .contentShape(Rectangle())
            .onTapGesture { if let id = finding.ids.first { SnagController.shared.show(requestId: id) } }
            .onHover { isHovered = $0 }
            .accessibilityAddTraits(.isButton)
            .contextMenu {
                ForEach(finding.ids.indices, id: \.self) { index in
                    Button("Show Request %d in Snag".localized(with: index + 1)) { SnagController.shared.show(requestId: finding.ids[index]) }
                }
                if let schema = finding.mismatch.schema {
                    Divider()
                    Button("Copy Schema Name (%@)".localized(with: schema)) { Pasteboard.copy(schema) }
                }
            }
            Divider()
        }
    }
}
