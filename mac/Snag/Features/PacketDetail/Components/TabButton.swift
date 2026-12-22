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

/// Tabs in a row, in named groups, or one menu when the pane is too narrow to show them all.
struct TabRow<Tab: Hashable>: View {
    struct Item {
        let tab: Tab
        let title: String
        var badge: String?
        /// The name in the menu, which has no group names beside it.
        var menuTitle: String?
    }

    struct Group {
        let title: String?
        let items: [Item]
    }

    let groups: [Group]
    @Binding var selection: Tab

    init(groups: [Group], selection: Binding<Tab>) {
        self.groups = groups
        _selection = selection
    }

    init(items: [Item], selection: Binding<Tab>) {
        self.init(groups: [Group(title: nil, items: items)], selection: selection)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                ForEach(groups.indices, id: \.self) { index in
                    if index > 0 { Color.separator.frame(width: 1, height: 14) }
                    if let title = groups[index].title {
                        Text(title)
                            .font(.snag(.label, .semibold))
                            .fixedSize()
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(groups[index].items, id: \.tab) { item in
                        TabButton(title: item.title, badge: item.badge, isSelected: selection == item.tab) {
                            selection = item.tab
                        }
                        .accessibilityLabel(item.menuTitle ?? item.title)
                    }
                }
            }
            Picker("", selection: $selection) {
                ForEach(groups.indices, id: \.self) { index in
                    Section {
                        ForEach(groups[index].items, id: \.tab) { Text($0.menuTitle ?? $0.title).tag($0.tab) }
                    }
                }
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
