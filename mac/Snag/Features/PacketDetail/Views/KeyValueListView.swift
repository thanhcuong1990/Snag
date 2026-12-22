import SwiftUI

/// Names and values, in sections that scroll together.
struct KeyValueSections: View {
    struct Section: Identifiable {
        let title: String?
        let viewModel: KeyValueViewModel

        var id: ObjectIdentifier { ObjectIdentifier(viewModel) }
    }

    let sections: [Section]
    let isRaw: Bool
    let emptyTitle: String

    var body: some View {
        let shown = sections.filter { !$0.viewModel.items.isEmpty }
        if shown.isEmpty {
            EmptyMessage(icon: "list.bullet.rectangle", title: emptyTitle)
        } else if isRaw {
            CodeTextView(text: shown.compactMap { $0.viewModel.keyValueRepresentation?.rawString }.joined(separator: "\n\n"))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { section in
                        if let title = section.title { SectionTitle(title: title) }
                        KeyValueRows(viewModel: section.viewModel)
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }
}

struct SectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.snag(.label, .semibold))
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct KeyValueRows: View {
    @ObservedObject var viewModel: KeyValueViewModel

    var body: some View {
        ForEach(Array(viewModel.items.enumerated()), id: \.offset) { _, item in
            let key = item.key ?? ""
            let hidden = viewModel.hiddenValues[key]
            let isRevealed = viewModel.revealedKeys.contains(key)
            KeyValueRow(name: key, value: (isRevealed ? hidden : nil) ?? item.value ?? "",
                        copied: hidden ?? item.value ?? "") {
                if hidden != nil {
                    ToolbarIconButton(
                        title: isRevealed ? "Hide this value".localized : "Show this value".localized,
                        icon: isRevealed ? "eye.slash" : "eye") {
                        if isRevealed { viewModel.revealedKeys.remove(key) } else { viewModel.revealedKeys.insert(key) }
                    }
                }
            }
        }
    }
}

/// A name beside its value, which can be selected or copied.
struct KeyValueRow<Accessory: View>: View {
    let name: String
    let value: String
    /// The value as captured, which Copy uses.
    let copied: String
    var nameWidth: CGFloat = 150
    @ViewBuilder var accessory: Accessory
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name)
                .foregroundStyle(Color.secondaryLabelColor)
                .frame(width: nameWidth, alignment: .leading)
            Text(value)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            accessory
            ToolbarIconButton(title: "Copy Value".localized, icon: "doc.on.doc") { Pasteboard.copy(copied) }
                .opacity(isHovered ? 1 : 0)
        }
        .font(.snag(.label))
        .padding(.horizontal, 12)
        .frame(minHeight: 24)
        .contentShape(Rectangle())
        .background(isHovered ? Color.secondaryLabelColor.opacity(0.08) : .clear)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Copy Value".localized) { Pasteboard.copy(copied) }
        }
    }
}
