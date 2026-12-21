import SwiftUI

struct KeyValueListView: View {
    @ObservedObject var viewModel: KeyValueViewModel
    @ObservedObject var languageManager = LanguageManager.shared
    @Environment(\.colorScheme) var colorScheme
    @State private var isRaw: Bool = false
    
    var body: some View {
        VStack(spacing: 0) {
            if isRaw {
                CodeTextView(text: viewModel.keyValueRepresentation?.rawString ?? "")
            } else if viewModel.items.isEmpty {
                Spacer()
                Text("No Headers".localized).foregroundStyle(Color.secondary)
                    .font(.system(size: 11, weight: .regular))
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(viewModel.items, id: \.key) { item in
                            let key = item.key ?? ""
                            let hidden = viewModel.hiddenValues[key]
                            let isRevealed = viewModel.revealedKeys.contains(key)
                            HStack(alignment: .top, spacing: 0) {
                                Text(key)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color.secondary)
                                    .frame(width: 150, alignment: .leading)
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 8)
                                
                                Text((isRevealed ? hidden : nil) ?? item.value ?? "")
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(Color.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 8)
                                    .fixedSize(horizontal: false, vertical: true)

                                if hidden != nil {
                                    Button {
                                        if isRevealed {
                                            viewModel.revealedKeys.remove(key)
                                        } else {
                                            viewModel.revealedKeys.insert(key)
                                        }
                                    } label: {
                                        Image(systemName: isRevealed ? "eye.slash" : "eye")
                                            .font(.system(size: 11))
                                            .foregroundStyle(Color.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 8)
                                    .help(isRevealed ? "Hide this value".localized : "Show this value".localized)
                                }
                            }
                            .contextMenu {
                                Button("Copy Value".localized) {
                                    Pasteboard.copy(hidden ?? item.value ?? "")
                                }
                            }
                            Divider()
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Spacer()
                DetailActionButton(title: "Raw".localized, iconName: "text.quote.rtl", isSelected: isRaw) {
                    isRaw.toggle()
                }
                
                DetailActionButton(title: "Copy".localized, iconName: "doc.on.doc") {
                    viewModel.copyToClipboard()
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color(nsColor: ThemeColor.contentBarColor))
        }
        .onAppear {
            viewModel.register()
            viewModel.didSelectPacket()
        }
    }
}
