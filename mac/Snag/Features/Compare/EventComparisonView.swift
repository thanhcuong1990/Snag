import SwiftUI

/// How the analytics events of run A and run B differ.
struct EventComparisonView: View {
    let result: EventComparison
    let count: Int

    var body: some View {
        if count == 0 {
            EmptyMessage(
                icon: "chart.bar", title: "No analytics events".localized,
                detail: "Snag reads events the app sends as JSON, such as to Amplitude, Segment, Mixpanel or your own server. Events in a private format, such as Firebase's, cannot be read.".localized)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    summary
                    tallies("Only in A".localized, result.onlyInA)
                    tallies("Only in B".localized, result.onlyInB)
                    tallies("Sent a Different Number of Times".localized, result.differentCounts)
                    if !result.repeated.isEmpty {
                        SectionHeader(title: "Different in Several Events".localized, count: result.repeated.count)
                        ForEach(result.repeated.indices, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 0) {
                                Text("%d events".localized(with: result.repeated[index].events))
                                    .font(.snag(.label))
                                    .foregroundStyle(Color.secondaryLabelColor)
                                    .padding(.horizontal, 12)
                                    .padding(.top, 6)
                                DifferenceRow(difference: result.repeated[index].difference).padding(.top, -4)
                                Divider()
                            }
                        }
                    }
                    if !result.changed.isEmpty {
                        SectionHeader(title: "Different Properties".localized, count: result.changed.count)
                        ForEach(result.changed.indices, id: \.self) { changed(result.changed[$0]) }
                    }
                }
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(result.isIdentical ? "Both runs sent the same events".localized : headline).font(.snag(.title, .semibold))
            Text(details).font(.snag(.label)).foregroundStyle(Color.secondaryLabelColor)
            if let run = result.runWithoutEvents {
                Label(EventComparison.noEventsWarning.localized(with: run), systemImage: "exclamationmark.triangle")
                    .font(.snag(.label))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .padding(12)
    }

    private var headline: String {
        let events = result.onlyInA.count + result.onlyInB.count + result.differentCounts.count
        let properties = result.repeated.count + result.changed.reduce(0) { $0 + $1.differences.count }
        return [
            events == 0 ? nil : events == 1 ? "1 event sent differently".localized : "%d events sent differently".localized(with: events),
            properties == 0 ? nil : properties == 1 ? "1 different property".localized : "%d different properties".localized(with: properties),
        ].compactMap { $0 }.joined(separator: ", ")
    }

    private var details: String {
        var parts = [result.matching == 1 ? "1 event matches".localized : "%d events match".localized(with: result.matching)]
        if result.ignored > 0 {
            parts.append(result.ignored == 1 ? "1 changing value left out".localized
                : "%d changing values left out".localized(with: result.ignored))
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func tallies(_ title: String, _ rows: [EventComparison.Tally]) -> some View {
        if !rows.isEmpty {
            SectionHeader(title: title, count: rows.count)
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                VStack(spacing: 0) {
                    EventNameRow(name: row.name, service: row.service, a: row.a.first, b: row.b.first) {
                        Text(row.a.isEmpty || row.b.isEmpty ? "\(max(row.a.count, row.b.count))×" : "A \(row.a.count)×, B \(row.b.count)×")
                    }
                    Divider()
                }
            }
        }
    }

    private func changed(_ pair: EventComparison.Pair) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            EventNameRow(name: pair.name, service: pair.service, a: pair.a, b: pair.b) {
                Text(pair.differences.count == 1 ? "1 difference".localized : "%d differences".localized(with: pair.differences.count))
            }
            ForEach(pair.differences.indices, id: \.self) { DifferenceRow(difference: pair.differences[$0]) }
                .padding(.leading, 16)
            Divider()
        }
    }
}

/// An event's name. Clicking it shows the request that carried it.
private struct EventNameRow<Trailing: View>: View {
    let name: String
    let service: String
    let a: String?
    let b: String?
    @ViewBuilder let trailing: Trailing
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Text(name).font(.snag(.body, .medium))
            Text(service).foregroundStyle(Color.secondaryLabelColor)
            Spacer(minLength: 8)
            trailing.foregroundStyle(Color.secondaryLabelColor).monospacedDigit()
        }
        .font(.snag(.label))
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isHovered ? Color.secondaryLabelColor.opacity(0.08) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { if let id = a ?? b { SnagController.shared.show(requestId: id) } }
        .onHover { isHovered = $0 }
        .help("Show the request in Snag".localized)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            if let a { Button("Show A in Snag".localized) { SnagController.shared.show(requestId: a) } }
            if let b { Button("Show B in Snag".localized) { SnagController.shared.show(requestId: b) } }
            Button("Copy Event Name".localized) { Pasteboard.copy(name) }
        }
    }
}
