import Foundation

/// One app on one device. Apps on a simulator all report the simulator's UDID.
enum SnagClientKey {

    nonisolated static func make(deviceId: String?, bundleId: String?) -> String? {
        guard let deviceId = deviceId?.lowercased(), !deviceId.isEmpty else { return nil }
        guard let bundleId = bundleId?.lowercased(), !bundleId.isEmpty else { return deviceId }
        return "\(deviceId)|\(bundleId)"
    }
}

extension SnagPacket {

    nonisolated var clientKey: String? {
        SnagClientKey.make(deviceId: device?.deviceId ?? control?.deviceId, bundleId: project?.bundleId)
    }
}
