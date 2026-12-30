import SwiftUI

/// The phases of two requests, A above B on one scale.
struct TimingComparisonView: View {
    let timing: TimingComparison

    private static let titleWidth: CGFloat = 72
    private static let valueWidth: CGFloat = 90

    private var longest: Double { timing.rows.flatMap { [$0.aMs ?? 0, $0.bMs ?? 0] }.max() ?? 0 }

    var body: some View {
        ComparisonSectionHeader(title: "Timing".localized, note: note)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(timing.rows, id: \.phase) { row in
                HStack(alignment: .top, spacing: 8) {
                    Text(row.phase == "total" ? "Total".localized : RequestTimingView.title(row.phase))
                        .frame(width: Self.titleWidth, alignment: .leading)
                    VStack(spacing: 2) {
                        bar("A", row.aMs, .secondaryLabelColor)
                        bar("B", row.bMs, .snagAccent)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.snag(.label))
        .padding(12)
    }

    private var note: String {
        guard let slower = timing.slower, let cause = timing.cause else { return "" }
        return (slower == .a ? "A" : "B") + ": " + cause.text { $0.localized }
    }

    private func bar(_ name: String, _ milliseconds: Double?, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Text(name).foregroundStyle(Color.secondaryLabelColor)
            GeometryReader { geometry in
                if let milliseconds, milliseconds > 0, longest > 0 {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color.opacity(0.6))
                        .frame(width: max(2, geometry.size.width * milliseconds / longest), height: 8)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(height: 14)
            .accessibilityHidden(true)
            Text(text(milliseconds))
                .monospacedDigit()
                .foregroundStyle((milliseconds ?? 0) > 0 ? Color.labelColor : Color.secondaryLabelColor)
                .frame(width: Self.valueWidth, alignment: .trailing)
        }
    }

    private func text(_ milliseconds: Double?) -> String {
        guard let milliseconds else { return "Not measured".localized }
        return milliseconds > 0 ? RequestTiming.format(milliseconds) : "–"
    }
}
