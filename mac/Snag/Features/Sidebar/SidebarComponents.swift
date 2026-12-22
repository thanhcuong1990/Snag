import SwiftUI

/// The shared look and behavior of every selectable sidebar row.
struct SidebarRowButton<Content: View>: View {
    let isSelected: Bool
    var indent: CGFloat = 0
    let action: () -> Void
    @ViewBuilder let content: Content

    @ObservedObject private var focus = SidebarFocus.shared
    @State private var isHovering = false

    var body: some View {
        Button {
            focus.isActive = true
            action()
        } label: {
            content
                .padding(.leading, 8 + indent)
                .padding(.trailing, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(fill))
                .overlay {
                    if isSelected && focus.isActive {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.55), lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovering = $0 }
        .padding(.horizontal, 8)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var fill: Color {
        if isSelected { return Color(nsColor: ThemeColor.rowSelectedColor) }
        return isHovering ? Color.secondaryLabelColor.opacity(0.1) : .clear
    }
}

struct SidebarSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.secondaryLabelColor)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SidebarChevron: View {
    let isCollapsed: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .rotationEffect(.degrees(isCollapsed ? 0 : 90))
            .frame(width: 10)
            .foregroundStyle(Color.secondaryLabelColor)
            .accessibilityHidden(true)
    }
}

/// How many requests there are, and how many failed since the device was last open.
struct SidebarCounts: View {
    let requests: Int
    let failures: Int
    var isSelected = false

    var body: some View {
        HStack(spacing: 6) {
            if failures > 0 {
                Text(failures.formatted())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color(nsColor: ThemeColor.statusRedColor)))
                    .help("New failed requests".localized)
            }
            if requests > 0 {
                Text(requests.formatted())
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondaryLabelColor)
            }
        }
        .monospacedDigit()
        .fixedSize()
    }
}
