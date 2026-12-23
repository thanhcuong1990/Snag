import SwiftUI

/// Chooses an app and which of its requests to look at.
struct AppRunBar: View {
    /// Tells two runs apart.
    var name: String?
    @Binding var side: AppRun
    let count: Int
    var choosesRun = true

    private static let maxRuns = 10

    var body: some View {
        HStack(spacing: 8) {
            if let name {
                Text(name)
                    .font(.snag(.body, .semibold))
                    .frame(width: 14, alignment: .leading)
            }
            ToolbarMenu(title: side.title) {
                ForEach(AppRun.sources) { source in
                    Button(source.title) {
                        side = AppRun(device: source.device, range: AppRun.runs(of: source.device).first ?? .all)
                    }
                }
            }
            .help("The app and device this run is from".localized)
            if choosesRun, let device = side.device {
                ToolbarMenu(title: title(of: side.range, on: device)) {
                    Button("All Requests".localized) { side.range = .all }
                    Divider()
                    ForEach(AppRun.runs(of: device).prefix(Self.maxRuns), id: \.self) { range in
                        Button(title(of: range, on: device)) { side.range = range }
                    }
                }
                .help("A new run starts after a minute without requests".localized)
            }
            Text(count == 1 ? "1 request".localized : "%lld requests".localized(with: count))
                .font(.snag(.label))
                .foregroundStyle(Color.secondaryLabelColor)
                .monospacedDigit()
            Spacer()
            if choosesRun {
                Button("New Run".localized) { side.range = RunRange(start: Date()) }
                    .controlSize(.small)
                    .disabled(side.device == nil)
                    .help("Count only requests that arrive from now on".localized)
            }
        }
        .toolbarRow()
    }

    private func title(of range: RunRange, on device: SnagDeviceController) -> String {
        guard let start = range.start else { return "All Requests".localized }
        let from = start.formatted(date: .omitted, time: .standard)
        guard let end = range.end else { return "Since %@".localized(with: from) }
        return "\(from) – \(end.formatted(date: .omitted, time: .standard))"
    }
}

struct SectionHeader: View {
    let title: String
    let count: Int
    var detail: String?

    var body: some View {
        HStack {
            Text(title).font(.snag(.label, .semibold))
            if let detail {
                Text(detail)
                    .font(.snag(.label))
                    .foregroundStyle(Color.secondaryLabelColor)
                    .lineLimit(1)
            }
            Spacer()
            Text("\(count)")
                .font(.snag(.label))
                .foregroundStyle(Color.secondaryLabelColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.controlBackgroundColor)
    }
}

/// An endpoint. Clicking it runs `action`.
struct EndpointRow<Trailing: View>: View {
    let endpoint: RunComparison.Endpoint
    /// Nil when there is nothing to fold.
    var isExpanded: Bool?
    @ViewBuilder let trailing: Trailing
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let isExpanded {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.snag(.caption, .semibold))
                        .foregroundStyle(Color.secondaryLabelColor)
                        .frame(width: 10)
                }
                Text(endpoint.method)
                    .font(.snag(.label))
                    .foregroundStyle(Color.method(endpoint.method))
                    .frame(width: PacketColumns.method, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(endpoint.title)
                        .font(.snag(.body, .medium))
                        .truncationMode(.middle)
                    Text(endpoint.server)
                        .font(.snag(.label))
                        .foregroundStyle(Color.secondaryLabelColor)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                trailing
                    .font(.snag(.label))
                    .foregroundStyle(Color.secondaryLabelColor)
                    .monospacedDigit()
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isHovered ? Color.secondaryLabelColor.opacity(0.08) : .clear)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { isHovered = $0 }
            .accessibilityAddTraits(.isButton)
            Divider()
        }
    }
}
