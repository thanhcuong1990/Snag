import SwiftUI

/// What can be done with a request, for its right-click menu and the menu above its details.
struct RequestActions: View {
    let packet: SnagPacket
    @ObservedObject private var comparison = ComparisonController.shared

    private var isSaved: Bool { SnagController.shared.selectedProjectController == nil }

    static func resend(_ packet: SnagPacket) {
        let draft = ComposerController.shared.newDraft(from: packet)
        SnagController.shared.selectCompose()
        RequestSender.shared.send(draft)
    }

    var body: some View {
        Button("Resend".localized) { Self.resend(packet) }
        Button("Edit & Resend".localized) {
            _ = ComposerController.shared.newDraft(from: packet)
            SnagController.shared.selectCompose()
        }
        if !isSaved {
            Button("Mock Response…".localized) { MocksWindowController.shared.mock(packet) }
            Button("Break My App…".localized) { BreakController.shared.open(packet) }
        }
        Divider()
        Button("Copy URL".localized) {
            if let url = packet.displayInfo?.url { Pasteboard.copy(url) }
        }
        Button("Copy cURL".localized) {
            if let curl = packet.displayInfo?.toCurlCommand() { Pasteboard.copy(curl) }
        }
        Button("Copy for AI".localized) {
            if let brief = packet.brief(now: Date()) { Pasteboard.copy(brief) }
        }
        Button("Copy Link".localized) { Pasteboard.copy(RequestLink.url(for: packet.id).absoluteString) }
        Button("Export as HAR…".localized) { HARExport.save([packet], name: packet.project?.projectName) }
        Divider()
        if let base = comparison.base, base !== packet {
            Button("Compare with “%@”".localized(with: base.shortTitle)) { comparison.compare(base, packet) }
        }
        if comparison.base === packet {
            Button("Deselect for Compare".localized) { comparison.base = nil }
        } else {
            Button("Select for Compare".localized) { comparison.base = packet }
        }
        Divider()
        if isSaved {
            Button("Delete".localized) { SavedPacketStore.shared.delete(packet: packet) }
        } else {
            Button("Save Request".localized) { SavedPacketStore.shared.save(packet: packet) }
        }
    }
}
