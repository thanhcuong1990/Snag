import SwiftUI

/// Whether the selected request worked, how long it took, and how that compares with earlier calls.
struct OverviewView: View {
    let packet: SnagPacket?
    @ObservedObject private var languageManager = LanguageManager.shared
    @State private var history: EndpointHistory?
    @State private var updates = 0

    /// A packet object is updated in place, so its identity does not show that its response arrived.
    private struct Version: Equatable {
        let id: String?
        let status: String?
        let end: Date?
        let updates: Int
    }

    private var version: Version {
        Version(id: packet?.id, status: packet?.requestInfo?.statusCode, end: packet?.requestInfo?.endDate, updates: updates)
    }

    var body: some View {
        ScrollView {
            if let packet, let info = packet.requestInfo {
                VStack(alignment: .leading, spacing: 0) {
                    OverviewFigures(packet: packet, info: info, history: history)
                    Color.separator.frame(height: 1)
                    if let history, history.calls.count > 1 {
                        EndpointHistoryView(history: history)
                        Color.separator.frame(height: 1)
                    }
                    OverviewDetails(packet: packet, info: info)
                    if let timing = info.timing {
                        Color.separator.frame(height: 1)
                        RequestTimingView(timing: timing, start: packet.startedAt, end: info.endDate)
                    }
                }
            }
        }
        .onReceive(SnagController.shared.packetUpdatedPublisher) { updated in
            if updated.id == packet?.id { updates += 1 }
        }
        .onChange(of: version, initial: true) {
            let device = SnagController.shared.selectedProjectController?.selectedDeviceController
            history = packet.flatMap { EndpointHistory(of: $0, in: device?.packets ?? []) }
        }
    }
}

// MARK: - Sections

struct OverviewSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.snag(.label, .semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

private struct OverviewFigures: View {
    let packet: SnagPacket
    let info: SnagRequestInfo
    let history: EndpointHistory?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) { figures(isCompact: false) }
            VStack(alignment: .leading, spacing: 6) { figures(isCompact: true) }
        }
        .padding(12)
    }

    private func figures(isCompact: Bool) -> some View {
        Group {
            duration(isCompact: isCompact)
            OverviewFigure(
                title: "Sent".localized, icon: "arrow.up",
                value: size(info.requestBodyByteCount),
                note: note(type: info.requestContentType, headers: info.requestHeaders), isCompact: isCompact)
            OverviewFigure(
                title: "Received".localized, icon: "arrow.down",
                value: size(info.responseDataByteCount),
                note: info.isResponseBodyIncomplete ? incompleteNote
                    : note(type: info.responseContentType, headers: info.responseHeaders), isCompact: isCompact)
        }
    }

    private var incompleteNote: String {
        info.responseDataByteCount > 0 ? "Only the start was captured".localized : "The body was not captured".localized
    }

    @ViewBuilder
    private func duration(isCompact: Bool) -> some View {
        if let seconds = info.duration {
            OverviewFigure(
                title: "Duration".localized, icon: "clock",
                value: OverviewRepresentation.formatDuration(seconds * 1_000),
                note: durationNote, isWarning: history?.slowdown != nil, isCompact: isCompact)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let timedOut = packet.hasTimedOut(now: context.date)
                OverviewFigure(
                    title: "Duration".localized, icon: "clock",
                    value: info.isAwaitingResponse
                        ? (timedOut ? "Timed out" : "Waiting").localized : "Unknown".localized,
                    note: nil, isWarning: timedOut, isCompact: isCompact)
            }
        }
    }

    private var durationNote: String? {
        if info.mockId != nil { return "Mocked by Snag".localized }
        if info.simulated != nil { return "Changed by a test condition".localized }
        if info.resentFrom != nil { return "Sent from your Mac".localized }
        return history?.slowdown.map { slowdown in
            let times = slowdown.times.formatted(
                .number.precision(.fractionLength(slowdown.times < 10 ? 1 : 0)).locale(.measurement))
            let text = String(format: "%@× slower than usual".localized, times)
            return slowdown.cause.map { text + ": " + $0.text { $0.localized } } ?? text
        }
    }

    private func size(_ bytes: Int) -> String {
        bytes == 0 ? "–" : OverviewRepresentation.formatBytes(bytes)
    }

    private func note(type: String?, headers: [String: String]?) -> String? {
        let mime = type?.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces)
        let count = headers?.count ?? 0
        let headerCount = count == 1 ? "1 header".localized : String(format: "%d headers".localized, count)
        return [mime, count > 0 ? headerCount : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

private struct OverviewFigure: View {
    let title: String
    let icon: String
    let value: String
    let note: String?
    var isWarning = false
    /// One row with the title beside the value, for a narrow pane.
    let isCompact: Bool

    var body: some View {
        Group {
            if isCompact {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    titleText.frame(width: 56, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        valueText(.body)
                        noteText
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: icon).accessibilityHidden(true)
                        titleText
                    }
                    .foregroundStyle(Color.secondaryLabelColor)
                    valueText(.figure)
                    noteText
                }
                .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.snag(.label))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        Text(title).foregroundStyle(Color.secondaryLabelColor)
    }

    private func valueText(_ size: TextSize) -> some View {
        Text(value)
            .font(.snag(size, .medium).monospacedDigit())
            .fixedSize()
    }

    @ViewBuilder
    private var noteText: some View {
        if let note, !note.isEmpty {
            Text(note)
                .foregroundStyle(isWarning ? Color.statusOrange : Color.secondaryLabelColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
