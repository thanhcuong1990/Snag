import SwiftUI

struct TabButton: View {
    let title: String
    var badge: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.snag(.body, isSelected ? .semibold : .regular))
                if let badge {
                    Text(badge)
                        .font(.snag(.caption, .semibold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondaryLabelColor.opacity(0.16)))
                }
            }
            .foregroundStyle(isSelected ? Color.snagAccent : Color.secondaryLabelColor)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                Rectangle().fill(isSelected ? Color.snagAccent : .clear).frame(height: 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Tabs in a row, or one menu when the pane is too narrow to show them all.
struct TabRow<Tab: Hashable>: View {
    struct Item {
        let tab: Tab
        let title: String
        var badge: String?
    }

    let items: [Item]
    @Binding var selection: Tab

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                ForEach(items, id: \.tab) { item in
                    TabButton(title: item.title, badge: item.badge, isSelected: selection == item.tab) {
                        selection = item.tab
                    }
                }
            }
            Picker("", selection: $selection) {
                ForEach(items, id: \.tab) { Text($0.title).tag($0.tab) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
    }
}

extension View {
    /// The row that holds tabs and what applies to the open one.
    func tabBar() -> some View {
        padding(.horizontal, 12)
            .frame(height: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.bar)
            .overlay(alignment: .bottom) { Color.separator.frame(height: 1) }
    }
}
