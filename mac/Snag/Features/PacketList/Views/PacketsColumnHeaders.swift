import SwiftUI

struct PacketsColumnHeaders: View {
    let columns: PacketColumns
    @ObservedObject var languageManager = LanguageManager.shared

    var body: some View {
        HStack(spacing: PacketColumns.spacing) {
            Text("Code".localized).frame(width: PacketColumns.status, alignment: .leading)
            Text("Method".localized).frame(width: PacketColumns.method, alignment: .leading)
            Text("Request".localized).frame(maxWidth: .infinity, alignment: .leading)
            if columns.showsTiming {
                Text("Timing".localized)
                    .frame(width: PacketColumns.timing, alignment: .leading)
                    .help("When each request ran, next to the ones made around the same time".localized)
            }
            Text("Duration".localized).frame(width: PacketColumns.duration, alignment: .trailing)
            if columns.showsSize {
                Text("Size".localized).frame(width: PacketColumns.size, alignment: .trailing)
            }
            if columns.showsTime {
                Text("Time".localized).frame(width: PacketColumns.time, alignment: .trailing)
            }
        }
        .padding(.horizontal, PacketColumns.horizontalPadding)
        .columnHeader()
    }
}
