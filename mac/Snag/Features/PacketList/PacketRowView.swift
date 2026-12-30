import SwiftUI

struct PacketRowView: View {
    @ObservedObject var packet: SnagPacket
    @ObservedObject var secrets = SecretVisibility.shared
    let isSelected: Bool
    let bar: RequestTimeline.Bar?
    let columns: PacketColumns
    var isInStream = false
    @State private var isHovered = false

    static let height: CGFloat = 40

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private var info: SnagRequestInfo? { packet.requestInfo }
    private var quiet: Color { isSelected ? .white.opacity(0.8) : .secondaryLabelColor }

    var body: some View {
        HStack(spacing: PacketColumns.spacing) {
            RequestStatusText(packet: packet, color: isSelected ? .white : nil)
                .padding(.leading, isInStream ? 14 : 0)
                .frame(width: PacketColumns.status, alignment: .leading)
            Text(info?.requestMethod?.rawValue ?? "")
                .font(.snag(.label))
                .foregroundStyle(isSelected ? .white : Color.method(info?.requestMethod?.rawValue))
                .frame(width: PacketColumns.method, alignment: .leading)
            name
            if columns.showsTiming {
                TimingBar(bar: bar, color: isSelected ? .white : hasFailed ? .statusRed : .snagAccent)
                    .frame(width: PacketColumns.timing)
            }
            duration.frame(width: PacketColumns.duration, alignment: .trailing)
            if columns.showsSize {
                Text(size).frame(width: PacketColumns.size, alignment: .trailing)
            }
            if columns.showsTime {
                Text(info?.startDate.map(Self.timeFormatter.string) ?? "")
                    .frame(width: PacketColumns.time, alignment: .trailing)
            }
        }
        .font(.snag(.label).monospacedDigit())
        .foregroundStyle(quiet)
        .lineLimit(1)
        .padding(.horizontal, PacketColumns.horizontalPadding)
        .frame(height: Self.height)
        .background(fill)
        .overlay(alignment: .bottom) { Color.separator.opacity(isSelected ? 0 : 0.7).frame(height: 1) }
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var hasFailed: Bool { packet.hasFailed(now: Date()) }

    private var fill: Color {
        if isSelected { return .snagAccent }
        if hasFailed { return .statusRed.opacity(isHovered ? 0.14 : 0.08) }
        return isHovered ? .secondaryLabelColor.opacity(0.08) : .clear
    }

    private var name: some View {
        let url = secrets.url(info?.url) ?? ""
        let title = RequestTitle(url: url)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(title.name)
                    .font(.snag(.body, .medium))
                    .foregroundStyle(isSelected ? .white : Color.labelColor)
                    .truncationMode(.middle)
                if info?.mockId != nil {
                    badge("MOCK".localized, .statusOrange, help: "Snag returned this response, not the server".localized)
                }
                if let simulated = info?.simulated {
                    simulationBadge(simulated)
                }
                if info?.resentFrom != nil {
                    badge("RESENT".localized, .snagAccent, help: "A tool or script sent this from your Mac, not the app".localized)
                }
            }
            Text(info?.error.map(secrets.text) ?? title.detail)
                .foregroundStyle(info?.error == nil || isSelected ? quiet : Color.statusRed)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(url)
    }

    private func simulationBadge(_ simulated: String) -> some View {
        switch simulated {
        case "delayed": badge("SLOWED".localized, .statusOrange, help: "Bad Day delayed this request".localized)
        case "replayed": badge("REPLAY".localized, .statusOrange, help: "This response is from a saved session, not the server".localized)
        case "not_recorded": badge("REPLAY".localized, .statusOrange, help: "The saved session has no answer to this request".localized)
        default: badge("BAD DAY".localized, .statusOrange, help: "Bad Day made this request fail".localized)
        }
    }

    private func badge(_ text: String, _ color: Color, help: String) -> some View {
        Text(text)
            .font(.snag(.caption, .semibold))
            .fixedSize()
            .foregroundStyle(isSelected ? .white : color)
            .padding(.horizontal, 4)
            .overlay(RoundedRectangle(cornerRadius: Radius.badge).strokeBorder(isSelected ? .white : color, lineWidth: 1))
            .help(help)
    }

    private var size: String {
        guard let count = info?.responseDataByteCount, count > 0 else { return "–" }
        return OverviewRepresentation.formatBytes(count)
    }

    @ViewBuilder
    private var duration: some View {
        if let duration = info?.duration {
            Text(OverviewRepresentation.formatDuration(duration * 1_000))
        } else if info?.isAwaitingResponse == true {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(OverviewRepresentation.formatDuration(context.date.timeIntervalSince(packet.startedAt) * 1_000))
            }
        } else {
            Text("–")
        }
    }
}

/// The status as a word or code, or a spinner while the response has not arrived.
struct RequestStatusText: View {
    @ObservedObject var packet: SnagPacket
    /// Replaces the status color.
    var color: Color?

    var body: some View {
        Group {
            if packet.requestInfo?.isAwaitingResponse == true {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if packet.hasTimedOut(now: context.date) {
                        Text("Timeout".localized)
                            .foregroundStyle(color ?? .statusRed)
                            .help("No response after %d seconds. The app may be paused in the background, or the request was lost."
                                .localized(with: Int(SnagRequestInfo.responseTimeout)))
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7, anchor: .leading)
                            .accessibilityLabel("Waiting".localized)
                    }
                }
            } else {
                Text(code)
                    .foregroundStyle(color ?? .status(packet.requestInfo?.statusCode))
            }
        }
        .font(.snag(.label, .semibold).monospacedDigit())
    }

    private var code: String {
        guard packet.requestInfo?.failedWithoutResponse != true else { return "Failed".localized }
        return packet.requestInfo?.statusCode ?? "–"
    }
}

private struct TimingBar: View {
    let bar: RequestTimeline.Bar?
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            if let bar {
                let end = bar.end ?? 1
                let width = max(3, geometry.size.width * (end - bar.start))
                RoundedRectangle(cornerRadius: 2)
                    .fill(color.opacity(bar.end == nil ? 0.35 : 0.85))
                    .frame(width: width, height: 6)
                    .offset(x: min(geometry.size.width * bar.start, geometry.size.width - width))
                    .frame(maxHeight: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}
