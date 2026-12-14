import AppKit
import Combine
import SwiftUI

@main
enum NibMain {
    static func main() {
        if let exitCode = SelfTest.runIfRequested() { exit(exitCode) }
        if let exitCode = MainActor.assumeIsolated({ Snapshots.renderIconIfRequested() }) { exit(exitCode) }
        if let exitCode = MainActor.assumeIsolated({ Snapshots.renderDMGBackgroundIfRequested() }) { exit(exitCode) }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = SettingsStore.shared
    private lazy var runner = CommandRunner(settings: settings)
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private let settingsRouter = SettingsRouter()
    /// The app that was in front before Settings opened; it gets focus back on close.
    private var appBeforeSettings: NSRunningApplication?
    private var registeredHotKeys: [UInt32] = []
    private var subscriptions = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        if let directory = Snapshots.requestedDirectory {
            Snapshots.render(into: directory, settingsWindow: makeSettingsWindow)
            return
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: "Nib")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        Indicator.shared.onOpenSettings = { [weak self] in self?.openSettings() }
        AppUpdater.shared.start()

        // Re-register when shortcuts or languages change; release them all while one is being recorded.
        settings.$shortcuts.combineLatest(settings.$isRecordingShortcut, settings.$languages)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.registerHotKeys() }
            .store(in: &subscriptions)

        if !TextBridge.isTrusted { TextBridge.requestTrust() }
        if settings.accessMode == .service { settings.refreshServiceConfig() }
        if !settings.requestSettings().canRun || settings.shortcuts.isEmpty { openSettings() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    // MARK: Hotkeys

    private func registerHotKeys() {
        registeredHotKeys.forEach(HotKeyCenter.shared.unregister)
        registeredHotKeys = []
        guard !settings.isRecordingShortcut else { return }

        var conflicts = Set<String>()
        let commands = settings.commands
        for (commandID, shortcut) in settings.shortcuts {
            guard let command = commands.first(where: { $0.id == commandID }) else { continue }
            if let id = HotKeyCenter.shared.register(shortcut, handler: { [weak self] in self?.runner.run(command) }) {
                registeredHotKeys.append(id)
            } else {
                conflicts.insert(commandID)
            }
        }
        if settings.conflictingShortcuts != conflicts { settings.conflictingShortcuts = conflicts }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false

        if !TextBridge.isTrusted {
            menu.addItem(item("Allow Accessibility Access…", #selector(openAccessibility),
                              symbol: "exclamationmark.triangle.fill"))
            menu.addItem(.separator())
        }

        for group in settings.groups {
            menu.addItem(.sectionHeader(title: group.name))
            for command in group.commands {
                let entry = item(command.title, #selector(runFromMenu(_:)),
                                 symbol: CommandStyle.symbol(for: command.id))
                entry.representedObject = command.id
                if let shortcut = settings.shortcuts[command.id], let key = shortcut.keyEquivalent {
                    entry.keyEquivalent = key
                    entry.keyEquivalentModifierMask = shortcut.menuModifierMask
                }
                // While recording, voice items finish the recording.
                entry.isEnabled = !runner.isBusy || (runner.isRecording && command.isVoice)
                if command.isVoice && !settings.voiceAvailable {
                    entry.isEnabled = false
                    entry.toolTip = settings.accessMode == .service
                        ? "Voice needs your own OpenAI or xAI key (Settings → AI Models)."
                        : "\(settings.provider.config.shortName) can’t transcribe audio. Choose OpenAI or xAI in Settings → AI Models."
                }
                menu.addItem(entry)
            }
        }

        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(openSettings), key: ",", symbol: "gearshape"))
        let update = item("Check for Updates…", #selector(checkForUpdates), symbol: "arrow.down.circle")
        update.isEnabled = AppUpdater.shared.canCheckForUpdates
        menu.addItem(update)
        menu.addItem(item("Quit Nib", #selector(quit), key: "q", symbol: "power"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "", symbol: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return item
    }

    @objc private func runFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let command = settings.command(id: id) else { return }
        // Let the menu finish closing so focus is back in the target app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.runner.run(command) }
    }

    @objc private func checkForUpdates() { AppUpdater.shared.checkForUpdates() }

    @objc private func openAccessibility() {
        TextBridge.requestTrust()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc func openSettings() { showSettings(page: nil) }
    @objc private func openAbout() { showSettings(page: .about) }

    /// While Settings is open Nib is a regular app with a Dock icon and menu bar;
    /// closing the window returns it to the menu bar only (see settingsWillClose).
    private func showSettings(page: SettingsPage?) {
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(router: settingsRouter))
            let window = configureSettingsWindow(hosting)
            window.setFrameAutosaveName("NibSettings")
            if !window.setFrameUsingName("NibSettings") { window.center() }
            NotificationCenter.default.addObserver(self, selector: #selector(settingsWillClose(_:)),
                                                   name: NSWindow.willCloseNotification, object: window)
            settingsWindow = window
        }
        if let page { settingsRouter.page = page }
        if let front = NSWorkspace.shared.frontmostApplication, front != .current {
            appBeforeSettings = front
        }
        let wasMenuBarOnly = NSApp.activationPolicy() != .regular
        let alreadyFront = NSApp.isActive || NSWorkspace.shared.frontmostApplication == .current
        NSApp.setActivationPolicy(.regular)
        settingsWindow?.makeKeyAndOrderFront(nil)
        if wasMenuBarOnly && alreadyFront {
            // Opened again from Finder or the Dock (or first launch): macOS made Nib frontmost while it
            // was still menu-bar-only. Becoming a regular app in that state leaves it without working
            // event routing: menus appear but never receive a click, and the app looks frozen.
            // Handing activation away and taking it back gives it a normal activation.
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let window = self?.settingsWindow, window.isVisible else { return }
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        } else {
            NSApp.activate()
        }
    }

    @objc private func settingsWillClose(_ notification: Notification) {
        // Drop the Dock icon and menu bar, and give focus back to the app you were in.
        // (Not NSApp.hide: that would also hide the indicator panel.)
        DispatchQueue.main.async { [weak self] in
            NSApp.setActivationPolicy(.accessory)
            if let previous = self?.appBeforeSettings, !previous.isTerminated {
                previous.activate()
            }
            self?.appBeforeSettings = nil
        }
    }

    private func makeSettingsWindow(_ page: SettingsPage) -> NSWindow {
        configureSettingsWindow(NSHostingController(rootView: SettingsView(page: page)))
    }

    /// A modern unified-toolbar window; SwiftUI drives its title, toolbar and sidebar.
    private func configureSettingsWindow(_ hosting: NSHostingController<SettingsView>) -> NSWindow {
        hosting.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .automatic
        window.isReleasedWhenClosed = false
        // NIB_SNAPSHOT_HEIGHT lets --snapshot capture pages that scroll.
        let height = ProcessInfo.processInfo.environment["NIB_SNAPSHOT_HEIGHT"].flatMap(Double.init) ?? 640
        window.setContentSize(NSSize(width: 820, height: height))
        return window
    }

    @objc private func quit() { NSApp.terminate(nil) }

    /// Shown in the menu bar while Settings is open; also gives text fields ⌘C/⌘V/⌘A/⌘Z.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(item("About Nib", #selector(openAbout)))
        appMenu.addItem(item("Check for Updates…", #selector(checkForUpdates)))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Settings…", #selector(openSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Nib", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Nib", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        return main
    }
}
