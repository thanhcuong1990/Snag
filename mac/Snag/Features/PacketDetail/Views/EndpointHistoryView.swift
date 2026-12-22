import SwiftUI

/// The calls to the same endpoint as bars, oldest first. A bar opens its request.
struct EndpointHistoryView: View {
    let history: EndpointHistory

    private static let barHeight: CGFloat = 32
    private static let barWidth: CGFloat = 12
    private static let spacing: CGFloat = 4

    private var isFailure: Bool { history.current.hasFailed(now: Date()) }

    /// What the current call is most useful to compare with.
    private var reference: SnagPacket? {
        (isFailure ? history.lastSuccess : nil) ?? history.earlier.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title.fixedSize()
                    Spacer(minLength: 8)
                    compareButton.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    title
                    compareButton
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: 12) {
                    bars(history.calls[...])
                    summaryText.fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        bars(history.calls[...])
                        bars(history.calls.suffix(14))
                        bars(history.calls.suffix(8))
                    }
                    summaryText.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
    }

    private var title: some View {
        OverviewSectionTitle(title: String(format: "Same endpoint, last %d calls".localized, history.calls.count))
    }

    @ViewBuilder
    private var compareButton: some View {
        if let reference {
            Button {
                ComparisonController.shared.compare(reference, history.current)
            } label: {
                Text((isFailure && history.lastSuccess != nil
                    ? "Compare with last success" : "Compare with previous").localized)
            }
            .buttonStyle(.link)
            .font(.snag(.label))
        }
    }

    private var summaryText: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(summary, id: \.self) { Text($0) }
        }
        .font(.snag(.label))
        .foregroundStyle(Color.secondaryLabelColor)
    }

    private func bars(_ shown: ArraySlice<SnagPacket>) -> some View {
        let longest = shown.compactMap { $0.requestInfo?.duration }.max() ?? 0
        return HStack(alignment: .bottom, spacing: Self.spacing) {
            ForEach(shown) { call in
                bar(call, longest: longest)
            }
        }
    }

    private func bar(_ call: SnagPacket, longest: TimeInterval) -> some View {
        let share = longest > 0 ? (call.requestInfo?.duration ?? 0) / longest : 0
        let isCurrent = call.id == history.current.id
        return Button {
            open(call)
        } label: {
            RoundedRectangle(cornerRadius: 2)
                .fill(color(of: call, isCurrent: isCurrent))
                .frame(width: Self.barWidth, height: max(3, Self.barHeight * share))
                .frame(height: Self.barHeight, alignment: .bottom)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(description(of: call))
        .accessibilityLabel(description(of: call))
    }

    private func color(of call: SnagPacket, isCurrent: Bool) -> Color {
        if call.hasFailed(now: Date()) { return .statusRed.opacity(isCurrent ? 1 : 0.6) }
        guard isCurrent else { return .secondaryLabelColor.opacity(0.45) }
        return history.slowdown == nil ? .snagAccent : .statusOrange
    }

    private func description(of call: SnagPacket) -> String {
        let info = call.requestInfo
        let status = info?.isAwaitingResponse == true
            ? (call.hasTimedOut(now: Date()) ? "Timed out" : "Waiting").localized : info?.statusCode
        let duration = info?.duration.map { OverviewRepresentation.formatDuration($0 * 1_000) }
        return [status, duration, Self.time(call.startedAt)].compactMap { $0 }.joined(separator: ", ")
    }

    private var summary: [String] {
        var parts: [String] = []
        if isFailure {
            if let success = history.lastSuccess {
                parts.append(String(format: "Last worked: %@".localized, description(of: success)))
            } else {
                parts.append("No earlier call worked".localized)
            }
        } else if let usual = history.usualDuration {
            parts.append(String(format: "Usually %@".localized, OverviewRepresentation.formatDuration(usual * 1_000)))
        }
        parts.append(String(
            format: "%d of %d failed".localized, history.failureCount(now: Date()), history.calls.count))
        return parts
    }

    private static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .standard)
            : date.formatted(date: .abbreviated, time: .standard)
    }

    private func open(_ call: SnagPacket) {
        do {
            try SnagController.shared.reveal(packetId: call.id)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
