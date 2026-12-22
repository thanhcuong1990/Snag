import Cocoa

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    var window: NSWindow!

    private var screenParametersObserver: NSObjectProtocol?
    private var didWakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        // Initialize core controller
        _ = SnagController.shared

        // Initialize Sparkle for auto-updates
        _ = SparkleManager.shared

        // Setup application menu
        SnagMenu.setup()

        CaptureControl.shared.prepare()
        TrafficHistory.shared.start()
        QueryServer.shared.start()

        // Create and configure main window using helper extension
        window = NSWindow.createMainWindow(contentViewController: ViewController())
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()

        // Apply persisted appearance
        applyPersistedAppearance()

        // Mitigates QuartzCore `CA::OGL::new_metal_context` aborts seen after
        // sleep/wake or external-display reconfiguration: prompt AppKit to
        // recreate layer backing on the next runloop tick.
        registerDisplayResilienceObservers()

        NSApp.activate(ignoringOtherApps: true)
    }

    private func registerDisplayResilienceObservers() {
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshWindowBacking() }
        }

        didWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshWindowBacking() }
        }
    }

    private func refreshWindowBacking() {
        // Runs one main-actor hop after the notification, so WindowServer has
        // finished its own display reconfiguration before views are marked dirty.
        guard let window else { return }
        window.contentView?.needsDisplay = true
        window.viewsNeedDisplay = true
        window.invalidateShadow()
    }

    private func applyPersistedAppearance() {
        let appearanceValue = SettingsManager.shared.appearanceMode
        
        switch appearanceValue {
        case SnagConstants.appearanceLight:
            NSApp.appearance = NSAppearance(named: .aqua)
        case SnagConstants.appearanceDark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        default:
            NSApp.appearance = nil
        }
    }

    func applicationWillTerminate(_ aNotification: Notification) {
        QueryServer.shared.stop()
        TrafficHistory.shared.flush()
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
        }
        if let didWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(didWakeObserver)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "snag" {
            if url.host?.lowercased() == RequestLink.host {
                openRequestLink(url)
            } else {
                CaptureControl.shared.handle(url)
            }
        }
    }

    private func openRequestLink(_ url: URL) {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        do {
            try SnagController.shared.reveal(packetId: RequestLink.id(from: url))
        } catch {
            let alert = NSAlert()
            alert.messageText = "Can’t open this request".localized
            alert.informativeText = error.localizedDescription
            alert.beginSheetModal(for: window)
        }
    }

    @objc func minimizeWindow(_ sender: Any?) {
        NSApp.hide(sender)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }
}
