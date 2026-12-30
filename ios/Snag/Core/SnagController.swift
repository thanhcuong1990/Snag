import Foundation

/// Turns captured URLSession tasks and logs into packets for the browser.
/// Runs on the browser's queue.
actor SnagController {

    nonisolated let isInternalLoggingEnabled: Bool
    private nonisolated let allowsMocks: Bool

    private nonisolated let queue: DispatchSerialQueue
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private nonisolated let browser: SnagBrowser
    private var settings: SnagSettings
    private var sessionInjector: SnagSessionInjector?

    private var carriersByTask: [ObjectIdentifier: SnagCarrier] = [:]
    private var lastCarrierGC = Date()
    private var symbols = SnagCaller.Symbols()

    private var isTakingScreenshot = false

    private let appInfo: SnagAppInfo

    init(settings: SnagSettings) {
        let queue = DispatchSerialQueue(label: "com.snag.injectController")
        self.queue = queue
        self.settings = settings
        self.isInternalLoggingEnabled = settings.enableInternalLogging
        var appInfo = SnagAppInfo(
            bundleId: Bundle.main.bundleIdentifier,
            isReactNative: NSClassFromString("RCTBridge") != nil,
            supportsMocks: settings.allowsMocks,
            supportsSimulation: settings.allowsMocks
        )
        appInfo.supportsScreenshots = settings.allowsScreenshots
        self.appInfo = appInfo
        self.browser = SnagBrowser(settings: settings, appInfo: appInfo, queue: queue)
        self.allowsMocks = settings.allowsMocks
    }

    /// Starts capturing requests and looking for the desktop app. Call once.
    nonisolated func start() {
        if allowsMocks { SnagMockURLProtocol.install() }
        let injector = SnagSessionInjector(delegate: self)
        injector.install()
        enqueue { controller in
            controller.sessionInjector = injector
            controller.loadSlowMetadata()
        }
        browser.start(delegate: self)
    }

    /// Callable from any thread.
    nonisolated func send(log: SnagLog) {
        enqueue { controller in
            let packet = SnagPacket(
                id: UUID().uuidString,
                requestInfo: nil,
                project: controller.settings.project,
                device: controller.settings.device,
                log: log
            )
            controller.browser.send(packet: packet)
        }
    }

    /// Marks the request as answered by a mock rule. Callable from any thread.
    nonisolated func didMock(_ task: URLSessionTask, ruleId: String) {
        enqueue { $0.carrier(with: task).mockId = ruleId }
    }

    /// Marks the request as changed by a test condition. Callable from any thread.
    nonisolated func didSimulate(_ task: URLSessionTask, label: String) {
        enqueue { $0.carrier(with: task).simulated = label }
    }

    /// Records a mock's or a replayed response. URLSession does not report it to the injector reliably.
    nonisolated func didRespond(to task: URLSessionTask, with response: HTTPURLResponse, body: Data) {
        enqueue { controller in
            let carrier = controller.carrier(with: task)
            carrier.shouldSkipBody = false
            carrier.data = nil
            carrier.append(data: body)
            carrier.response = response
        }
    }

    nonisolated func metricsSnapshot() -> SnagMetrics {
        let queueSnapshot = browser.queueMetricsSnapshot()
        let trustSnapshot = SnagTrustStore.shared.metricsSnapshot()

        return SnagMetrics(
            preAuthQueue: SnagQueueMetrics(
                queuedPackets: queueSnapshot.queuedPackets,
                droppedPackets: queueSnapshot.droppedPackets,
                enqueuedPackets: queueSnapshot.enqueuedPackets
            ),
            trust: SnagTrustMetrics(
                trustedServerCount: trustSnapshot.trustedServerCount,
                mismatchCount: trustSnapshot.mismatchCount
            )
        )
    }

    private nonisolated func enqueue(_ work: @escaping @Sendable (isolated SnagController) -> Void) {
        queue.async { self.assumeIsolated(work) }
    }

    /// Fills in the app icon and IP address, which are slow to read.
    private func loadSlowMetadata() {
        if settings.project?.appIcon == nil {
            settings.project?.appIcon = SnagUtility.appIcon()
        }
        if settings.device?.ipAddress == nil {
            settings.device?.ipAddress = SnagUtility.ipAddress()
        }
        browser.updateIdentity(project: settings.project, device: settings.device)
    }

    // MARK: - Carriers

    private func makeCarrier(task: URLSessionTask) -> SnagCarrier {
        let carrier = SnagCarrier(task: task, maxBodyBytes: settings.maxBodyCaptureBytes)
        if let url = SnagTaskRequest.original(of: task)?.url,
           url.host == "localhost" || url.host == "127.0.0.1" {
            // Skip Metro bundle/local dev server body data to avoid hangs/circular dependencies
            carrier.shouldSkipBody = true
        }
        return carrier
    }

    private func carrier(with task: URLSessionTask) -> SnagCarrier {
        let key = ObjectIdentifier(task)
        if let existing = carriersByTask[key] {
            // Address-reuse guard: weak ref must still point to *this* task.
            // A nil weak ref or a different live instance means the entry is stale
            // (old task deallocated, address reused for a new task).
            if let held = existing.urlSessionTask, held === task {
                existing.followRedirect()
                return existing
            }
            carriersByTask.removeValue(forKey: key)
        }
        let carrier = makeCarrier(task: task)
        carriersByTask[key] = carrier
        gcStaleCarriersIfNeeded()
        return carrier
    }

    private func gcStaleCarriersIfNeeded() {
        let now = Date()
        guard now.timeIntervalSince(lastCarrierGC) > 5 else { return }
        lastCarrierGC = now
        carriersByTask = carriersByTask.filter { $0.value.urlSessionTask != nil }
    }

    private func sendInitialPacketIfNeeded(_ carrier: SnagCarrier) {
        guard !carrier.hasSentInitialPacket else { return }
        send(carrier: carrier)
        carrier.hasSentInitialPacket = true
    }

    private func send(carrier: SnagCarrier) {
        // Skip carriers that never captured a request (e.g. URLSessionStreamTask,
        // or a stale entry hit via address reuse). Such rows render as empty rows
        // on the Mac side.
        guard carrier.didCaptureRequest else { return }

        var packet = carrier.packet()
        packet.project = settings.project
        packet.device = settings.device

        if let delegate = settings.carrierDelegate {
            guard let modified = delegate.snagCarrierWillSendRequest(packet) else { return }
            packet = modified
        }

        browser.send(packet: packet)
    }

    // MARK: - Handshake & Control

    private func sendHelloPacket() {
        let packet = SnagPacket(
            id: UUID().uuidString,
            requestInfo: nil,
            project: settings.project,
            device: settings.device
        )
        browser.send(packet: packet)
    }

    private func sendHandshakePackets() {
        sendAppInfo()
        browser.send(packet: SnagPacket(control: SnagControl(type: "logStreamingStatusRequest")))
    }

    private func sendAppInfo() {
        browser.send(packet: SnagPacket(control: SnagControl(type: "appInfoResponse", appInfo: appInfo)))
    }

    private func handleControl(_ control: SnagControl) {
        switch control.type {
        case "appInfoRequest":
            sendAppInfo()
        case "logStreamingControl":
            guard let shouldStream = control.shouldStreamLogs else { return }
            Task {
                if shouldStream {
                    await SnagLogInterceptor.shared.startCapturing()
                } else {
                    await SnagLogInterceptor.shared.stopCapturing()
                }
            }
        case "screenshotRequest":
            takeScreenshot(knownHash: control.screenshot?.hash)
        default:
            break
        }
    }

    /// One at a time, so a slow device skips pictures instead of falling behind.
    private func takeScreenshot(knownHash: String?) {
        guard settings.allowsScreenshots, !isTakingScreenshot else { return }
        isTakingScreenshot = true
        Task.detached(priority: .utility) {
            let screenshot = await SnagScreen.capture(knownHash: knownHash)
            self.enqueue { controller in
                controller.isTakingScreenshot = false
                var control = SnagControl(type: "screenshot")
                control.screenshot = screenshot
                controller.browser.send(packet: SnagPacket(project: controller.settings.project, device: controller.settings.device, control: control))
            }
        }
    }
}

// MARK: - SnagBrowserDelegate

extension SnagController: SnagBrowserDelegate {
    nonisolated func browserDidConnect() {
        assumeIsolated { controller in
            controller.sendHelloPacket()
            controller.sendHandshakePackets()
        }
    }

    nonisolated func browserDidDisconnect() {
        Task { await SnagLogInterceptor.shared.pauseSystemLog() }
    }

    nonisolated func browserDidReceive(_ packet: SnagPacket) {
        guard let control = packet.control else { return }
        assumeIsolated { $0.handleControl(control) }
    }
}

// MARK: - SnagSessionInjectorDelegate

extension SnagController: SnagSessionInjectorDelegate {
    nonisolated func sessionInjector(_ injector: SnagSessionInjector, startOf task: URLSessionTask) -> SnagSimulator.Start {
        guard allowsMocks else { return .now }
        let start = SnagSimulator.shared.start(task)
        if case .waiting = start { return start }
        if let plan = SnagSimulator.plan(of: task) { didSimulate(task, label: plan.label) }
        return start
    }

    nonisolated func sessionInjector(_ injector: SnagSessionInjector, didStart dataTask: URLSessionTask) {
        let stack = SnagCaller.capture()
        let now = Date()
        enqueue { controller in
            let carrier = controller.carrier(with: dataTask)
            if !carrier.hasSentInitialPacket {
                carrier.startDate = now
                carrier.caller = controller.symbols.names(of: stack)
            }
            controller.sendInitialPacketIfNeeded(carrier)
        }
    }

    nonisolated func sessionInjector(_ injector: SnagSessionInjector, didReceiveResponse dataTask: URLSessionTask, response: URLResponse) {
        enqueue { controller in
            let carrier = controller.carrier(with: dataTask)
            controller.sendInitialPacketIfNeeded(carrier)
            carrier.response = response
            controller.send(carrier: carrier)
        }
    }

    nonisolated func sessionInjector(_ injector: SnagSessionInjector, didReceiveData dataTask: URLSessionTask, data: Data) {
        enqueue { controller in
            let carrier = controller.carrier(with: dataTask)
            // `didRespond` recorded what Snag answered.
            guard carrier.mockId == nil, carrier.simulated == nil || carrier.simulated == "delayed" else { return }
            carrier.append(data: data)
        }
    }

    nonisolated func sessionInjector(_ injector: SnagSessionInjector, didFinish dataTask: URLSessionTask, error: String?) {
        let now = Date()
        let timing = SnagTaskTiming.read(from: dataTask, until: now)
        enqueue { controller in
            let carrier = controller.carrier(with: dataTask)
            carrier.error = error
            carrier.timing = timing
            carrier.complete(at: now)
            controller.send(carrier: carrier)
            controller.carriersByTask.removeValue(forKey: ObjectIdentifier(dataTask))
        }
    }
}
