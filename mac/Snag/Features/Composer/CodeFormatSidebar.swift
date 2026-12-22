import SwiftUI

/// Vertical list of available `ExportFormat`s. Clicking a row selects it.
struct CodeFormatSidebar: View {
    @Binding var selection: ExportFormat
    var formats: [ExportFormat] = ExportFormat.allCases

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(formats) { format in
                    row(format)
                }
            }
            .padding(.vertical, 4)
        }
        .frame(width: 180)
        .background(Color.bar)
    }

    @ViewBuilder
    private func row(_ format: ExportFormat) -> some View {
        let isSelected = format == selection
        Button(action: { selection = format }) {
            HStack {
                Text(format.displayName)
                    .font(.snag(.body))
                    .foregroundStyle(isSelected ? Color.white : Color.labelColor)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.control).fill(isSelected ? Color.snagAccent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
