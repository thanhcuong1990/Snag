/// Called on Snag's background queue for every captured request.
public protocol SnagCarrierDelegate: AnyObject, Sendable {
    /// Return the packet to send, a changed copy, or nil to drop it.
    func snagCarrierWillSendRequest(_ request: SnagPacket) -> SnagPacket?
}

public extension SnagCarrierDelegate {
    func snagCarrierWillSendRequest(_ request: SnagPacket) -> SnagPacket? {
        return request
    }
}
