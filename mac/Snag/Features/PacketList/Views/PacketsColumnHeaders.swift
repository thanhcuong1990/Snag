import SwiftUI

struct PacketsColumnHeaders: View {
    @ObservedObject var viewModelWrapper: PacketsViewModelWrapper
    let columns: PacketColumns
    @ObservedObject var languageManager = LanguageManager.shared
    
    var body: some View {
        HStack(spacing: 0) {
            Text("Code".localized)
                .padding(.leading, 8)
                .frame(width: PacketColumns.status, alignment: .leading)
                .overlay(headerSeparator, alignment: .trailing)
            
            Text("Method".localized)
                .padding(.leading, 8)
                .frame(width: PacketColumns.method, alignment: .leading)
                .overlay(headerSeparator, alignment: .trailing)
            
            Text("URL".localized)
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(headerSeparator, alignment: .trailing)
            
            Text("Duration".localized)
                .padding(.leading, 8)
                .frame(width: PacketColumns.duration, alignment: .leading)
                .overlay(headerSeparator, alignment: .trailing)
            
            if columns.showsRequestSize {
                Text("Request".localized)
                    .padding(.leading, 8)
                    .frame(width: PacketColumns.size, alignment: .leading)
                    .overlay(headerSeparator, alignment: .trailing)
            }
            
            if columns.showsResponseSize {
                Text("Response".localized)
                    .padding(.leading, 8)
                    .frame(width: PacketColumns.size, alignment: .leading)
                    .overlay(headerSeparator, alignment: .trailing)
            }
            
            // Sortable Time column
            Button(action: { viewModelWrapper.toggleSortOrder() }) {
                HStack(spacing: 4) {
                    Text("Time".localized)
                    Image(systemName: viewModelWrapper.sortOrder == .ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .padding(.leading, 8)
                .frame(width: PacketColumns.time, alignment: .leading)
            }
            .buttonStyle(PlainButtonStyle())
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Color.secondaryLabelColor)
        .padding(.horizontal, PacketColumns.horizontalPadding)
        .frame(height: 28)
        .background(Color.controlBackgroundColor)
    }
    
    private var headerSeparator: some View {
        Rectangle()
            .fill(Color.secondaryLabelColor.opacity(0.2))
            .frame(width: 1, height: 12)
    }
}
