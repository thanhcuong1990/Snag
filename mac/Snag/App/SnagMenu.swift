import Cocoa

@MainActor
class SnagMenu {
    static let shared = SnagMenu()

    private init() {
        // Observe language changes and rebuild the menu
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(languageDidChange),
            name: .languageDidChange,
            object: nil
        )
    }

    
    @objc private func languageDidChange() {
        buildMenu()
    }
    
    static func setup() {
        // Ensure shared instance exists to start observing
        _ = shared
        shared.buildMenu()
    }
    
    private func buildMenu() {
        let mainMenu = NSMenu()
        
        // App Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        
        appMenu.addItem(withTitle: "About Snag".localized, action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let updatesItem = NSMenuItem(title: "Check for Updates...".localized, action: #selector(SparkleManager.checkForUpdates), keyEquivalent: "")
        updatesItem.target = SparkleManager.shared
        appMenu.addItem(updatesItem)
        appMenu.addItem(NSMenuItem.separator())
        let settingsItem = NSMenuItem(title: "Settings…".localized,
                                      action: #selector(SettingsWindowController.show(_:)),
                                      keyEquivalent: ",")
        settingsItem.target = SettingsWindowController.shared
        appMenu.addItem(settingsItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide Snag".localized, action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        
        let hideOthersItem = appMenu.addItem(withTitle: "Hide Others".localized, action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.withModifierMask([.command, .option])
        
        appMenu.addItem(withTitle: "Show All".localized, action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit Snag".localized, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        
        // Edit Menu
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        
        let editMenu = NSMenu(title: "Edit".localized)
        editMenuItem.submenu = editMenu
        
        editMenu.addItem(withTitle: "Undo".localized, action: #selector(UndoManager.undo), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo".localized, action: #selector(UndoManager.redo), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut".localized, action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy".localized, action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste".localized, action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All".localized, action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Find...".localized, action: #selector(FindActionResponder.performFindPanelAction(_:)), keyEquivalent: "f")

        // Request Menu
        let requestMenuItem = NSMenuItem()
        mainMenu.addItem(requestMenuItem)

        let requestMenu = NSMenu(title: "Request".localized)
        requestMenuItem.submenu = requestMenu

        let newDraftItem = NSMenuItem(title: "New Draft".localized,
                                      action: #selector(RequestMenuActions.newDraft(_:)),
                                      keyEquivalent: "n")
        newDraftItem.target = RequestMenuActions.shared
        requestMenu.addItem(newDraftItem)

        let sendItem = NSMenuItem(title: "Send".localized,
                                  action: #selector(RequestMenuActions.sendActiveDraft(_:)),
                                  keyEquivalent: "\r")
        sendItem.target = RequestMenuActions.shared
        requestMenu.addItem(sendItem)

        let cancelItem = NSMenuItem(title: "Cancel Send".localized,
                                    action: #selector(RequestMenuActions.cancelActiveDraft(_:)),
                                    keyEquivalent: ".")
        cancelItem.target = RequestMenuActions.shared
        requestMenu.addItem(cancelItem)

        requestMenu.addItem(NSMenuItem.separator())

        let duplicateItem = NSMenuItem(title: "Duplicate Draft".localized,
                                       action: #selector(RequestMenuActions.duplicateActiveDraft(_:)),
                                       keyEquivalent: "d")
        duplicateItem.withModifierMask([.command, .shift])
        duplicateItem.target = RequestMenuActions.shared
        requestMenu.addItem(duplicateItem)

        let closeItem = NSMenuItem(title: "Close Draft".localized,
                                   action: #selector(RequestMenuActions.closeActiveDraft(_:)),
                                   keyEquivalent: "")
        closeItem.target = RequestMenuActions.shared
        requestMenu.addItem(closeItem)

        // View Menu
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)

        let viewMenu = NSMenu(title: "View".localized)
        viewMenuItem.submenu = viewMenu

        let onlyLocalItem = NSMenuItem(title: "Only Devices on This Mac".localized,
                                       action: #selector(ViewMenuActions.toggleOnlyLocalDevices(_:)),
                                       keyEquivalent: "")
        onlyLocalItem.tag = ViewMenuActions.Tag.onlyLocalDevices.rawValue
        onlyLocalItem.target = ViewMenuActions.shared
        viewMenu.addItem(onlyLocalItem)

        let focusSidebarItem = NSMenuItem(title: "Move Focus to Sidebar".localized,
                                          action: #selector(ViewMenuActions.focusSidebar(_:)),
                                          keyEquivalent: "1")
        focusSidebarItem.withModifierMask([.command, .option])
        focusSidebarItem.target = ViewMenuActions.shared
        viewMenu.addItem(focusSidebarItem)

        let detailsItem = NSMenuItem(title: "Details Right of the List".localized,
                                     action: #selector(ViewMenuActions.toggleDetailsPosition(_:)),
                                     keyEquivalent: "2")
        detailsItem.withModifierMask([.command, .option])
        detailsItem.tag = ViewMenuActions.Tag.detailsPosition.rawValue
        detailsItem.target = ViewMenuActions.shared
        viewMenu.addItem(detailsItem)

        viewMenu.addItem(NSMenuItem.separator())

        let secretsItem = NSMenuItem(title: "Show Secrets".localized,
                                     action: #selector(ViewMenuActions.toggleSecrets(_:)),
                                     keyEquivalent: "e")
        secretsItem.keyEquivalentModifierMask = [.command, .shift]
        secretsItem.tag = ViewMenuActions.Tag.secrets.rawValue
        secretsItem.target = ViewMenuActions.shared
        viewMenu.addItem(secretsItem)

        let secretNamesItem = NSMenuItem(title: "Secret Names…".localized,
                                         action: #selector(SettingsWindowController.show(_:)),
                                         keyEquivalent: "")
        secretNamesItem.target = SettingsWindowController.shared
        viewMenu.addItem(secretNamesItem)

        // Capture Menu
        let captureMenuItem = NSMenuItem()
        mainMenu.addItem(captureMenuItem)

        let captureMenu = NSMenu(title: "Capture".localized)
        captureMenuItem.submenu = captureMenu

        let actions = FixtureCaptureMenuActions.shared

        let toggleItem = NSMenuItem(title: "Start Recording".localized,
                                    action: #selector(FixtureCaptureMenuActions.toggleRecording(_:)),
                                    keyEquivalent: "r")
        toggleItem.withModifierMask([.command, .shift])
        toggleItem.tag = FixtureCaptureMenuActions.Tag.toggleRecording.rawValue
        toggleItem.target = actions
        captureMenu.addItem(toggleItem)

        captureMenu.addItem(NSMenuItem.separator())

        let folderItem = NSMenuItem(title: "Choose Capture Folder…".localized,
                                    action: #selector(FixtureCaptureMenuActions.chooseFolder(_:)),
                                    keyEquivalent: "")
        folderItem.tag = FixtureCaptureMenuActions.Tag.chooseFolder.rawValue
        folderItem.target = actions
        captureMenu.addItem(folderItem)

        let deviceScopeItem = NSMenuItem(title: "Record Selected Device Only".localized,
                                         action: #selector(FixtureCaptureMenuActions.toggleSelectedDeviceOnly(_:)),
                                         keyEquivalent: "")
        deviceScopeItem.tag = FixtureCaptureMenuActions.Tag.selectedDeviceOnly.rawValue
        deviceScopeItem.target = actions
        captureMenu.addItem(deviceScopeItem)

        let filterItem = NSMenuItem(title: "Host Filter…".localized,
                                    action: #selector(FixtureCaptureMenuActions.editHostFilter(_:)),
                                    keyEquivalent: "")
        filterItem.tag = FixtureCaptureMenuActions.Tag.hostFilter.rawValue
        filterItem.target = actions
        captureMenu.addItem(filterItem)

        let revealItem = NSMenuItem(title: "Reveal Capture Folder".localized,
                                    action: #selector(FixtureCaptureMenuActions.revealFolder(_:)),
                                    keyEquivalent: "")
        revealItem.tag = FixtureCaptureMenuActions.Tag.revealFolder.rawValue
        revealItem.target = actions
        captureMenu.addItem(revealItem)

        captureMenu.addItem(NSMenuItem.separator())

        let mocksItem = NSMenuItem(title: "Mocks…".localized,
                                   action: #selector(MocksWindowController.show(_:)),
                                   keyEquivalent: "m")
        mocksItem.withModifierMask([.command, .shift])
        mocksItem.target = MocksWindowController.shared
        captureMenu.addItem(mocksItem)

        let breakItem = NSMenuItem(title: "Break My App…".localized, action: #selector(BreakController.show(_:)), keyEquivalent: "")
        breakItem.target = BreakController.shared
        captureMenu.addItem(breakItem)

        let storyItem = NSMenuItem(title: "Flow Story…".localized, action: #selector(StoryController.show(_:)), keyEquivalent: "")
        storyItem.target = StoryController.shared
        captureMenu.addItem(storyItem)

        let runsItem = NSMenuItem(title: "Compare Runs…".localized,
                                  action: #selector(RunComparisonController.show(_:)),
                                  keyEquivalent: "")
        runsItem.target = RunComparisonController.shared
        captureMenu.addItem(runsItem)

        for (title, action) in [
            ("Flow Check…", #selector(InsightsController.showFlow(_:))),
            ("Traffic Check…", #selector(InsightsController.showCheck(_:))),
            ("API Changes…", #selector(InsightsController.showChanges(_:))),
            ("API Spec…", #selector(InsightsController.showSpec(_:))),
            ("Analytics Events…", #selector(InsightsController.showEvents(_:))),
        ] {
            let item = NSMenuItem(title: title.localized, action: action, keyEquivalent: "")
            item.target = InsightsController.shared
            captureMenu.addItem(item)
        }

        for (title, action) in [
            ("Bad Day…", #selector(SimulationController.showBadDay(_:))),
            ("Replay a Session…", #selector(SimulationController.showReplay(_:))),
        ] {
            let item = NSMenuItem(title: title.localized, action: action, keyEquivalent: "")
            item.target = SimulationController.shared
            captureMenu.addItem(item)
        }

        captureMenu.addItem(NSMenuItem.separator())
        HistoryMenuActions.shared.addItems(to: captureMenu)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)

        let windowMenu = NSMenu(title: "Window".localized)
        windowMenuItem.submenu = windowMenu

        windowMenu.addItem(withTitle: "Hide Window".localized, action: #selector(AppDelegate.minimizeWindow(_:)), keyEquivalent: "w")

        NSApp.mainMenu = mainMenu
    }
}

@MainActor
final class RequestMenuActions: NSObject, NSMenuItemValidation {
    static let shared = RequestMenuActions()

    @objc func newDraft(_ sender: Any?) {
        _ = ComposerController.shared.newBlankDraft()
        SnagController.shared.selectCompose()
    }

    @objc func sendActiveDraft(_ sender: Any?) {
        guard let draft = ComposerController.shared.activeDraft else { return }
        RequestSender.shared.send(draft)
    }

    @objc func cancelActiveDraft(_ sender: Any?) {
        guard let id = ComposerController.shared.activeDraftId else { return }
        RequestSender.shared.cancel(id)
    }

    @objc func duplicateActiveDraft(_ sender: Any?) {
        guard let draft = ComposerController.shared.activeDraft else { return }
        let copy = RequestDraftStore.shared.duplicate(draft)
        ComposerController.shared.open(copy)
    }

    @objc func closeActiveDraft(_ sender: Any?) {
        guard let id = ComposerController.shared.activeDraftId else { return }
        ComposerController.shared.close(id)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let onComposer = SnagController.shared.route == .compose
        let hasActive = ComposerController.shared.activeDraftId != nil
        let isSending: Bool = {
            guard let id = ComposerController.shared.activeDraftId else { return false }
            return RequestSender.shared.isSending(draftId: id)
        }()

        switch menuItem.action {
        case #selector(newDraft(_:)):
            return true
        case #selector(sendActiveDraft(_:)):
            guard onComposer, let draft = ComposerController.shared.activeDraft else { return false }
            return !draft.data.url.isEmpty && !isSending
        case #selector(cancelActiveDraft(_:)):
            return onComposer && isSending
        case #selector(duplicateActiveDraft(_:)),
             #selector(closeActiveDraft(_:)):
            return onComposer && hasActive
        default:
            return true
        }
    }
}

extension NSMenuItem {
    @discardableResult
    func withModifierMask(_ mask: NSEvent.ModifierFlags) -> NSMenuItem {
        self.keyEquivalentModifierMask = mask
        return self
    }
}

@objc protocol FindActionResponder {
    func performFindPanelAction(_ sender: Any?)
}
