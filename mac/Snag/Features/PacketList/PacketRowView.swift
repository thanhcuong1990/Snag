import SwiftUI

struct PacketRowView: View {
    @ObservedObject var packet: SnagPacket
    @ObservedObject var secrets = SecretVisibility.shared
    let isSelected: Bool
    let isAlternate: Bool
    let columns: PacketColumns
    
    // MARK: - Static Formatters
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    // 3 significant digits, trailing zeros stripped — "228 ms", "1.23 s", "5 s".
    private static let durationFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.usesSignificantDigits = true
        f.maximumSignificantDigits = 3
        f.minimumSignificantDigits = 1
        return f
    }()
    
    // MARK: - Computed Properties
    
    private var isLoading: Bool {
        packet.requestInfo?.isAwaitingResponse ?? false
    }
    
    private var statusIcon: String {
        let code = packet.requestInfo?.statusCode ?? ""
        if isLoading { return "arrow.triangle.2.circlepath" }
        if code.isEmpty || code == "---" { return "circle" }
        if code == "ERR" { return "exclamationmark.triangle.fill" }
        if code.hasPrefix("2") || code == "200" { return "checkmark.circle.fill" }
        if code.hasPrefix("3") { return "arrow.right.circle.fill" }
        if code.hasPrefix("4") || code.hasPrefix("5") { return "exclamationmark.circle.fill" }
        return "circle.fill"
    }
    
    private var statusColor: Color {
        let code = packet.requestInfo?.statusCode ?? ""
        if isSelected { return .white }
        if isLoading { return .methodGet }
        if code.isEmpty || code == "---" { return .secondaryLabelColor }
        if code == "ERR" { return .statusRed }
        if code.hasPrefix("2") { return .statusGreen }
        if code.hasPrefix("3") { return .statusOrange }
        if code.hasPrefix("4") || code.hasPrefix("5") { return .statusRed }
        return .secondaryLabelColor
    }
    
    private var methodColor: Color {
        if isSelected { return .white }
        switch packet.requestInfo?.requestMethod {
        case .get?: return .methodGet
        case .post?: return .methodPost
        case .put?: return .methodPut
        case .patch?: return .methodPatch
        case .delete?: return .methodDelete
        default: return .secondaryLabelColor
        }
    }
    
    private var responseSize: String {
        formatByteCount(packet.requestInfo?.responseDataByteCount)
    }

    private var requestSize: String {
        formatByteCount(packet.requestInfo?.requestBodyByteCount)
    }
    
    private var timeString: String {
        guard let date = packet.requestInfo?.startDate else { return "" }
        return Self.timeFormatter.string(from: date)
    }

    // MARK: - Helpers
    
    private func formatDuration(from start: Date?, end: Date?, now: Date) -> String {
        if let start, let end {
            let ms = end.timeIntervalSince(start) * 1000
            return formatMS(ms)
        } else if let start {
            // Live counting
            let ms = now.timeIntervalSince(start) * 1000
            let str = formatMS(ms)
            // Ensure width stability if needed, or just return natural string
             return str
        }
        return ""
    }
    
    private func formatMS(_ ms: Double) -> String {
        if ms < 0 { return "0 ms" }
        let (value, unit) = ms < 1000 ? (ms, "ms") : (ms / 1000, "s")
        let formatted = Self.durationFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
        return "\(formatted) \(unit)"
    }
    
    private func formatByteCount(_ byteCount: Int?) -> String {
        guard let byteCount, byteCount > 0 else { return "-" }
        let count = Double(byteCount)
        if count < 1024 { return "\(byteCount) bytes" }
        if count < 1024 * 1024 { return String(format: "%.1f KB", count / 1024) }
        return String(format: "%.1f MB", count / (1024 * 1024))
    }
    
    // MARK: - Components
    
    @ViewBuilder
    private var durationView: some View {
        if let start = packet.requestInfo?.startDate, let end = packet.requestInfo?.endDate {
            // Static view for finished packets
            Text(formatDuration(from: start, end: end, now: Date()))
        } else {
            // Live view for active packets
             TimelineView(.periodic(from: .now, by: 1.0)) { context in
                Text(formatDuration(from: packet.requestInfo?.startDate,
                                    end: nil,
                                    now: context.date))
            }
        }
    }

    private var loadingStatus: some View {
        HStack(spacing: 6) {
            TimelineView(.animation(minimumInterval: 1/60)) { context in
                let rotation = (context.date.timeIntervalSinceReferenceDate * 360).remainder(dividingBy: 360)
                Image(systemName: statusIcon)
                    .font(.system(size: 11))
                    .rotationEffect(.degrees(rotation))
            }
            Text(packet.requestInfo?.statusCode ?? "---")
                .font(.system(size: 11, weight: .regular))
        }
        .foregroundStyle(statusColor)
    }

    private var timedOutStatus: some View {
        HStack(spacing: 6) {
            Image(systemName: "clock.badge.exclamationmark")
                .font(.system(size: 11))
            Text("Timeout".localized)
                .font(.system(size: 11, weight: .regular))
        }
        .foregroundStyle(isSelected ? Color.white : Color.statusOrange)
        .help("No response after %d seconds. The app may be paused in the background, or the request was lost.".localized(with: Int(SnagRequestInfo.responseTimeout)))
    }

    var body: some View {
        HStack(spacing: 0) {
            // Status Icon & Code
            Group {
                if isLoading {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if packet.hasTimedOut(now: context.date) {
                            timedOutStatus
                        } else {
                            loadingStatus
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: statusIcon)
                            .font(.system(size: 11))
                        Text(packet.requestInfo?.statusCode ?? "---")
                            .font(.system(size: 11, weight: .regular))
                    }
                    .foregroundStyle(statusColor)
                    .help(packet.requestInfo?.error.map(secrets.text) ?? "")
                }
            }
            .padding(.leading, 8)
            .frame(width: PacketColumns.status, alignment: .leading)
            
            // Method
            Text(packet.requestInfo?.requestMethod?.rawValue ?? "")
                .font(.system(size: 11, weight: .regular))
                .padding(.leading, 8)
                .foregroundStyle(methodColor)
                .frame(width: PacketColumns.method, alignment: .leading)
            
            if packet.requestInfo?.mockId != nil {
                Text("MOCK".localized)
                    .font(.system(size: 9, weight: .bold))
                    .fixedSize()
                    .foregroundStyle(isSelected ? Color.white : Color.statusOrange)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(isSelected ? Color.white : Color.statusOrange, lineWidth: 1))
                    .padding(.leading, 8)
                    .help("Snag returned this response, not the server".localized)
            }

            // URL
            Text(secrets.url(packet.requestInfo?.url) ?? "")
                .font(.system(size: 11, weight: .medium))
                .padding(.leading, 8)
                .foregroundStyle(isSelected ? Color.white : Color.urlTextColor)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            
            // Duration
            durationView
                .font(.system(size: 11).monospacedDigit())
                .padding(.leading, 8)
                .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondaryLabelColor)
                .frame(width: PacketColumns.duration, alignment: .leading)
                .transaction { $0.animation = nil }
            
            // Req. Size
            if columns.showsRequestSize {
                Text(requestSize)
                    .font(.system(size: 11).monospacedDigit())
                    .padding(.leading, 8)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondaryLabelColor)
                    .frame(width: PacketColumns.size, alignment: .leading)
            }
            
            // Size
            if columns.showsResponseSize {
                Text(responseSize)
                    .font(.system(size: 11).monospacedDigit())
                    .padding(.leading, 8)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondaryLabelColor)
                    .frame(width: PacketColumns.size, alignment: .leading)
            }
            
            // Time
            Text(timeString)
                .font(.system(size: 11).monospacedDigit())
                .padding(.leading, 8)
                .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondaryLabelColor)
                .frame(width: PacketColumns.time, alignment: .leading)
        }
        .padding(.horizontal, PacketColumns.horizontalPadding)
        .frame(height: 30)
        .background(
            ZStack {
                if isSelected {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(nsColor: ThemeColor.rowSelectedColor))
                } else if isAlternate {
                    Rectangle()
                        .fill(Color.packetListAlternateBackgroundColor)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
        )
    }
}
