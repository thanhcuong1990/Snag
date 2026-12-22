import Cocoa
import Combine

@MainActor
class SnagProjectController: NSObject, ObservableObject {
    
    @Published var projectName: String?
    @Published var bundleId: String?
    @Published var appIcon: String?
    
    @Published var deviceControllers: [SnagDeviceController] = []
    @Published var selectedDeviceController: SnagDeviceController? {
        didSet {
            NotificationCenter.default.post(name: SnagNotifications.didSelectDevice, object: nil)
        }
    }
    
    private var appInfoSubscriptions: [ObjectIdentifier: AnyCancellable] = [:]
    
    @discardableResult
    func addPacket(newPacket: SnagPacket) -> Bool {
        
        if let newProjectName = newPacket.project?.projectName, 
           (self.projectName == nil || self.projectName == "Unknown" || self.projectName != newProjectName) {
            self.projectName = newProjectName
        }
        
        if let newAppIcon = newPacket.project?.appIcon, (self.appIcon == nil || self.appIcon != newAppIcon) {
            self.appIcon = newAppIcon
        }
        
        if let newBundleId = newPacket.project?.bundleId, (self.bundleId == nil || self.bundleId != newBundleId) {
            self.bundleId = newBundleId
        }
        
        let id = (newPacket.device?.deviceId ?? newPacket.control?.deviceId)?.lowercased()
        let clientKey = newPacket.clientKey

        for deviceController in self.deviceControllers {
            if deviceController.clientKey == clientKey {
                let result = deviceController.addPacket(newPacket: newPacket)
                
                // Propagate bundleId from device appInfo if available
                if let appInfo = deviceController.appInfo, let newBundleId = appInfo.bundleId {
                    if self.bundleId != newBundleId {
                        self.bundleId = newBundleId
                    }
                }
                
                return result
            }
        }
        let deviceController = SnagDeviceController()
        deviceController.deviceId = id
        deviceController.clientKey = clientKey
        
        deviceController.addPacket(newPacket: newPacket)
        
        // Observe appInfo updates from this device controller
        observeDeviceController(deviceController)
        
        self.deviceControllers.append(deviceController)
        
        if self.deviceControllers.count == 1 {
            self.selectedDeviceController = self.deviceControllers.first
        }
        
        // Propagate bundleId from device appInfo if available
        if let appInfo = deviceController.appInfo, let newBundleId = appInfo.bundleId {
            if self.bundleId != newBundleId {
                self.bundleId = newBundleId
            }
        }
        
        return true
    }
    
    private func observeDeviceController(_ deviceController: SnagDeviceController) {
        appInfoSubscriptions[ObjectIdentifier(deviceController)] = NotificationCenter.default
            .publisher(for: SnagNotifications.didUpdateAppInfo, object: deviceController)
            .map { $0.userInfo?["bundleId"] as? String }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] bundleId in
                guard let self, self.bundleId != bundleId else { return }
                self.bundleId = bundleId
            }
    }

    func remove(_ device: SnagDeviceController) {
        appInfoSubscriptions[ObjectIdentifier(device)] = nil
        deviceControllers.removeAll { $0 === device }
        if selectedDeviceController === device {
            selectedDeviceController = deviceControllers.first
        }
    }
}
