import Foundation

/// A captured request as the history file stores it.
struct TrafficRecord: Sendable {

    struct Source: Codable, Equatable, Sendable {
        var projectName: String?
        var bundleId: String?
        var deviceId: String?
        var deviceName: String?
        var deviceDescription: String?
        var hostName: String?
        var ipAddress: String?
        var hostMachine: String?
    }

    let id: String
    let clientKey: String
    var receivedAt: Date
    let source: Source
    let appIcon: String?
    let info: SnagRequestInfo
}

extension TrafficRecord {

    /// Nil for a packet that holds no request or does not say which device sent it.
    init?(packet: SnagPacket) {
        guard let info = packet.requestInfo, let clientKey = packet.clientKey else { return nil }
        self.init(
            id: packet.id,
            clientKey: clientKey,
            receivedAt: packet.discoveryDate,
            source: Source(
                projectName: packet.project?.projectName,
                bundleId: packet.project?.bundleId,
                deviceId: packet.device?.deviceId ?? packet.control?.deviceId,
                deviceName: packet.device?.deviceName,
                deviceDescription: packet.device?.deviceDescription,
                hostName: packet.device?.hostName,
                ipAddress: packet.device?.ipAddress,
                hostMachine: packet.device?.hostMachine),
            appIcon: packet.project?.appIcon,
            info: info)
    }

    func makePacket() -> SnagPacket {
        let project = SnagProjectModel()
        project.projectName = source.projectName
        project.bundleId = source.bundleId
        project.appIcon = appIcon
        let device = SnagDeviceModel()
        device.deviceId = source.deviceId
        device.deviceName = source.deviceName
        device.deviceDescription = source.deviceDescription
        device.hostName = source.hostName
        device.ipAddress = source.ipAddress
        device.hostMachine = source.hostMachine
        return SnagPacket(id: id, requestInfo: info, project: project, device: device, receivedAt: receivedAt)
    }
}
