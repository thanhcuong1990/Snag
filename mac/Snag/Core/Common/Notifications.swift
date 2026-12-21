import Foundation

extension Notification.Name {
    static let focusPacketSearch = Notification.Name("focusPacketSearch")
    static let navigatePacketUp = Notification.Name("navigatePacketUp")
    static let navigatePacketDown = Notification.Name("navigatePacketDown")
}

extension Notification.Name {
    /// Posted with the revealed `SnagPacket` as the object.
    static let revealPacket = Notification.Name("revealPacket")
}
