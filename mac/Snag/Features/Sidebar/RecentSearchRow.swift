import SwiftUI

struct RecentSearchRow: View {
    let text: String
    let action: () -> Void
    let deleteAction: () -> Void
    @State private var isHovering = false
    
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.snag(.caption))
                .foregroundStyle(Color.secondaryLabelColor)
            
            Text(text)
                .font(.snag(.label))
                .foregroundStyle(Color.labelColor)
                .lineLimit(1)
            
            Spacer()
            
            if isHovering {
                Button(action: deleteAction) {
                    Image(systemName: "xmark")
                        .font(.snag(.caption, .medium))
                        .foregroundStyle(Color.secondaryLabelColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .background(isHovering ? Color.secondaryLabelColor.opacity(0.1) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, action)
        .accessibilityAction(named: "Delete".localized, deleteAction)
        .onHover { hover in
            isHovering = hover
        }
    }
}
