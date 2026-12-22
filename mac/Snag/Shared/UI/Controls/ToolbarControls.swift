import SwiftUI

/// An icon in a toolbar. The title is its tooltip and its VoiceOver name.
struct ToolbarIconButton: View {
    let title: String
    let icon: String
    var isOn = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.snag(.body))
                .foregroundStyle(isOn ? Color.snagAccent : Color.secondaryLabelColor)
                .frame(width: 26, height: 22)
                .background(RoundedRectangle(cornerRadius: Radius.control)
                    .fill(isHovered ? Color.secondaryLabelColor.opacity(0.12) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

/// A toolbar menu that shows its current choice, tinted when it narrows what is shown.
struct ToolbarMenu<Content: View>: View {
    let title: String
    var isActive = false
    @ViewBuilder let content: Content

    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.down").font(.snag(.caption, .semibold))
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .font(.snag(.label, .medium))
        .foregroundStyle(isActive ? Color.snagAccent : Color.secondaryLabelColor)
        .lineLimit(1)
        .frame(maxWidth: 200)
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: Radius.control)
            .fill(isActive ? Color.snagAccent.opacity(0.16) : Color.secondaryLabelColor.opacity(0.12)))
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.secondaryLabelColor)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused(focus)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button {
                    text = ""
                    onSubmit()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondaryLabelColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search".localized)
            }
        }
        .font(.snag(.body))
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(Color.secondaryLabelColor.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: Radius.control)
            .strokeBorder(focus.wrappedValue ? Color.snagAccent : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = true }
    }
}

extension View {
    /// One row of a toolbar.
    func toolbarRow() -> some View {
        padding(.horizontal, 12)
            .frame(height: BarHeight.toolbar)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.controlBackgroundColor)
    }

    /// The titles above a list's columns.
    func columnHeader() -> some View {
        font(.snag(.label, .medium))
            .foregroundStyle(Color.secondaryLabelColor)
            .lineLimit(1)
            .frame(height: BarHeight.columnHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.packetListAndDetailBackgroundColor)
            .overlay(alignment: .bottom) { Color.separator.frame(height: 1) }
    }
}
