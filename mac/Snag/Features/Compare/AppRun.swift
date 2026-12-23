import AppKit

/// One app on one device, with the part of its requests to look at.
struct AppRun: Equatable {

    weak var device: SnagDeviceController?
    var range = RunRange.all

    static func == (lhs: AppRun, rhs: AppRun) -> Bool { lhs.device === rhs.device && lhs.range == rhs.range }

    struct Source: Identifiable {
        let project: SnagProjectController
        let device: SnagDeviceController

        let title: String

        var id: ObjectIdentifier { ObjectIdentifier(device) }
    }

    @MainActor static var sources: [Source] {
        let found = SnagController.shared.projectControllers.flatMap { project in
            project.deviceControllers.map { device in
                let kind = device.appInfo?.isReactNative == true ? " · React Native" : ""
                let title = "\(project.projectName ?? "Unknown") · \(device.deviceName ?? "Unknown Device".localized)\(kind)"
                return Source(project: project, device: device, title: title)
            }
        }
        let uses = Dictionary(found.map { ($0.title, 1) }, uniquingKeysWith: +)
        return found.map { source in
            // Two emulators or phones of the same model have the same name.
            guard uses[source.title, default: 0] > 1, let id = source.device.deviceId else { return source }
            return Source(project: source.project, device: source.device, title: "\(source.title) (\(id.prefix(4)))")
        }
    }

    /// The devices with requests, the one used most recently first.
    @MainActor static var latestDevices: [SnagDeviceController] {
        sources.map(\.device).filter { !$0.packets.isEmpty }.sorted {
            ($0.packets.last?.discoveryDate ?? .distantPast) > ($1.packets.last?.discoveryDate ?? .distantPast)
        }
    }

    @MainActor static func runs(of device: SnagDeviceController) -> [RunRange] {
        RunRange.runs(in: device.packets.filter { $0.requestInfo?.resentFrom == nil }.map(\.discoveryDate))
    }

    @MainActor var title: String { source?.title ?? "No app".localized }
    @MainActor var source: Source? { Self.sources.first { $0.device === device } }

    @MainActor func calls(_ filter: RunFilter) -> [RunComparison.Call] {
        (device?.packets ?? []).compactMap { packet in
            guard let info = packet.requestInfo, range.contains(packet.discoveryDate), filter.includes(info) else { return nil }
            return RunComparison.Call(id: packet.id, info: info)
        }
    }
}

/// Runs work again after changes, once for a burst of them and never twice at a time.
@MainActor
final class LatestWork {

    private static let delay: Duration = .milliseconds(200)

    private let body: @MainActor () async -> Void
    private var isNeeded = false
    private var task: Task<Void, Never>?

    init(_ body: @escaping @MainActor () async -> Void) {
        self.body = body
    }

    func request() {
        isNeeded = true
        guard task == nil else { return }
        task = Task {
            var pause = Self.delay
            while isNeeded {
                try? await Task.sleep(for: pause)
                isNeeded = false
                let start = ContinuousClock.now
                await body()
                let took = ContinuousClock.now - start
                // Work that takes long runs less often, so steady traffic does not keep the Mac busy.
                pause = max(Self.delay, took * 3)
            }
            task = nil
        }
    }
}

extension SnagController {

    /// Shows a request in the main window, or says why it cannot.
    func show(requestId: String) {
        do {
            try reveal(packetId: requestId)
            NSApp.windows.first { $0.contentViewController is ViewController }?.makeKeyAndOrderFront(nil)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
