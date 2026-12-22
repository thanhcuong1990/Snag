import SwiftUI

struct KeyValueList: View {
    @ObservedObject var viewModel: KeyValueViewModel
    let isRaw: Bool
    let emptyTitle: String

    var body: some View {
        if viewModel.items.isEmpty {
            EmptyMessage(icon: "list.bullet.rectangle", title: emptyTitle)
        } else if isRaw, let text = viewModel.keyValueRepresentation?.rawString {
            CodeTextView(text: text)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    KeyValueRows(viewModel: viewModel)
                }
                .padding(.vertical, 4)
            }
        }
    }
}

/// The width of the names beside a list of values: the longest name, within limits.
enum NameColumn {
    static func width(for names: [String]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: TextSize.body.rawValue)
        let longest = names.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return min(max(longest.rounded(.up), 64), 220)
    }
}

private struct KeyValueRows: View {
    @ObservedObject var viewModel: KeyValueViewModel

    var body: some View {
        let nameWidth = NameColumn.width(for: viewModel.items.compactMap(\.key))
        ForEach(Array(viewModel.items.enumerated()), id: \.offset) { _, item in
            let key = item.key ?? ""
            let hidden = viewModel.hiddenValues[key]
            let isRevealed = viewModel.revealedKeys.contains(key)
            KeyValueRow(name: key, value: (isRevealed ? hidden : nil) ?? item.value ?? "",
                        copied: hidden ?? item.value ?? "", nameWidth: nameWidth, isCode: true) {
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
    let nameWidth: CGFloat
    /// Whether every character of the value matters, as in a token or an ID.
    var isCode = false
    @ViewBuilder var accessory: Accessory
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(name)
                .foregroundStyle(Color.secondaryLabelColor)
                .textSelection(.enabled)
                .frame(width: nameWidth, alignment: .leading)
            Text(value)
                .font(.system(size: TextSize.body.rawValue, design: isCode ? .monospaced : .default))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 0) {
                ToolbarIconButton(title: "Copy Value".localized, icon: "doc.on.doc") { Pasteboard.copy(copied) }
                    .opacity(isHovered ? 1 : 0)
                accessory
            }
        }
        .font(.snag(.body))
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .background(isHovered ? Color.secondaryLabelColor.opacity(0.08) : .clear)
        .overlay(alignment: .bottom) { Color.separator.opacity(0.7).frame(height: 1).padding(.leading, 12) }
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Copy Value".localized) { Pasteboard.copy(copied) }
        }
    }
}
