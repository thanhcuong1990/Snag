import SwiftUI

struct EmptySidebarState: View {
    var body: some View {
        VStack(spacing: 16) {
            Spacer()
                .frame(height: 40)
            
            ZStack {
                Circle()
                    .stroke(Color.secondaryLabelColor.opacity(0.2), lineWidth: 1)
                    .frame(width: 50, height: 50)
                
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.snag(.symbol))
                    .foregroundStyle(Color.secondaryLabelColor.opacity(0.5))
            }
            
            VStack(spacing: 6) {
                Text("No Apps Connected".localized)
                    .font(.snag(.body, .medium))
                    .foregroundStyle(Color.secondaryLabelColor)
                
                Text(String(format: "Waiting for devices on port %@...".localized, String(SnagConfiguration.netServicePort)))
                    .font(.snag(.caption))
                    .foregroundStyle(Color.secondaryLabelColor.opacity(0.6))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity)
    }
}
