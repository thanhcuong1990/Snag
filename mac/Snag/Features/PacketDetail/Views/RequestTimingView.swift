import SwiftUI

/// The phases of a request as bars on one time scale.
struct RequestTimingView: View {
    let timing: [RequestTiming]
    let start: Date
    let end: Date?

    private static let titleWidth: CGFloat = 64
    private static let valueWidth: CGFloat = 56

    private var phases: [RequestTiming.Phase] { timing.flatMap(\.phases) }

    /// The bar that stands out: where most of the time went.
    private var longest: RequestTiming.Phase? { phases.max { $0.milliseconds < $1.milliseconds } }

    var body: some View {
        let from = min(start, phases.map(\.start).min() ?? start)
        let to = max(end ?? from, phases.map(\.end).max() ?? from)
        VStack(alignment: .leading, spacing: 10) {
            OverviewSectionTitle(title: "Timing".localized)
            ForEach(Array(timing.enumerated()), id: \.offset) { _, request in
                VStack(alignment: .leading, spacing: 4) {
                    if let url = request.url {
                        Text(url).lineLimit(1).truncationMode(.middle).help(url)
                    }
                    ForEach(Array(request.phases.enumerated()), id: \.offset) { _, phase in
                        row(phase, from: from, length: to.timeIntervalSince(from))
                    }
                    if let note = note(request) {
                        Text(note).foregroundStyle(Color.secondaryLabelColor)
                    }
                }
            }
        }
        .font(.snag(.label))
        .padding(12)
    }

    private func row(_ phase: RequestTiming.Phase, from: Date, length: TimeInterval) -> some View {
        HStack(spacing: 8) {
            Text(Self.title(phase.name))
                .foregroundStyle(Color.secondaryLabelColor)
                .lineLimit(1)
                .frame(width: Self.titleWidth, alignment: .leading)
            GeometryReader { geometry in
                let scale = length > 0 ? geometry.size.width / length : 0
                let width = max(2, phase.end.timeIntervalSince(phase.start) * scale)
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.snagAccent.opacity(phase == longest ? 0.85 : 0.4))
                    .frame(width: width, height: 8)
                    .offset(x: min(phase.start.timeIntervalSince(from) * scale, geometry.size.width - width))
                    .frame(maxHeight: .infinity)
            }
            .frame(height: 14)
            .accessibilityHidden(true)
            Text(RequestTiming.format(phase.milliseconds))
                .monospacedDigit()
                .frame(width: Self.valueWidth, alignment: .trailing)
        }
        .help(Self.explanation(phase.name) ?? "")
        .accessibilityElement(children: .combine)
    }

    private func note(_ request: RequestTiming) -> String? {
        if request.fromCache == true { return "The response came from the device's cache".localized }
        return request.reusedConnection == true ? "Used a connection that was already open".localized : nil
    }

    private static func title(_ name: String) -> String {
        switch name {
        case "queued": "Queued".localized
        case "dns": "DNS".localized
        case "connect": "Connect".localized
        case "tls": "TLS".localized
        case "request": "Request".localized
        case "waiting": "Waiting".localized
        case "download": "Download".localized
        default: name
        }
    }

    private static func explanation(_ name: String) -> String? {
        switch name {
        case "queued": "Before the device began to work on the request".localized
        case "dns": "Looking up the server's address".localized
        case "connect": "Opening the connection".localized
        case "tls": "Agreeing on the encryption".localized
        case "request": "Sending the request".localized
        case "waiting": "Waiting for the server to answer".localized
        case "download": "Receiving the response".localized
        default: nil
        }
    }
}
