import SwiftUI

/// Tabs in a row, or one menu when the pane is too narrow to show them all.
struct DetailTabs: View {
    let tabs: [(type: DetailType, title: String)]
    @Binding var selection: DetailType

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                ForEach(tabs, id: \.type) { tab in
                    TabButton(title: tab.title, isSelected: selection == tab.type) {
                        selection = tab.type
                    }
                }
            }
            .fixedSize()

            Picker("", selection: $selection) {
                ForEach(tabs, id: \.type) { tab in
                    Text(tab.title).tag(tab.type)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
    }
}
