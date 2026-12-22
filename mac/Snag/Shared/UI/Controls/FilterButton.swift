import SwiftUI

/// A filter with how many items it would show.
struct FilterButton: View {
    let title: String
    let count: Int
    let isSelected: Bool
    var tint: Color = .snagAccent
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Text(count.formatted(.number.locale(.measurement)))
                    .monospacedDigit()
                    .opacity(0.75)
            }
            .font(.snag(.label, .medium))
            .foregroundStyle(isSelected ? tint : Color.secondaryLabelColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: Radius.control).fill(fill))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var fill: Color {
        if isSelected { return tint.opacity(0.16) }
        return isHovered ? Color.secondaryLabelColor.opacity(0.12) : .clear
    }
}
