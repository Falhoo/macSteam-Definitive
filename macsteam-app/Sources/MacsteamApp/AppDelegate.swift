import AppKit
import Dispatch
import MacGameFixKit
import NotProtonApp
import OnlineFixApp

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let appName = "macSteam"
    let store = ConfigStore()
    private var onlineFixRoutingGeneration = 0
    private var onlineFixRoutingTask: Task<Void, Never>?
    private var onlineFixHandoffTimer: DispatchSourceTimer?
    private let updaterManager = UpdaterManager.shared
    var window: NSWindow!
    var mainVC: MainViewController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        if enforceSingleInstance() { return }
        // Initialise the shared gate on the main thread before the background Steam
        // sync can enqueue a MainActor refresh; touching it lazily during window
        // construction can otherwise re-enter its dispatch_once initializer.
        _ = InstallGate.shared

        store.load()
        installOnlineFixRouting()
        HubcapStoreBridge.registerExecutable()
        updaterManager.start()
        // NotProton will not install while CrossOver looks unactivated, and the
        // activation is a file: put it back if something took it away.
        Task { await CrossOverCrack.activateIfNeeded() }
        // Bridgeplay's first start moves a "notproton" support folder into its own
        // unless its marker is already there; write it before it can start.
        BridgeplayFiles.protectAtLaunch()
        NotProtonEmbed.start()
        // MacGameFix's background agent ("Run from the menu bar") is what takes new
        // fixes, Wine modules and NotProton plugins as MacGameFix publishes them. It
        // is turned on the first time; after that the Settings switch decides.
        MacGameFixEmbed.startBackground()
        // Steam is pinned to the one client build macSteam supports. A Steam update
        // or a macSteam update leaves the two out of step, so put them back before
        // the window appears; Steam is only restarted if it was closed already.
        // Off the main actor: pinning Steam can download packages for minutes and the
        // window has to come up while it runs.
        Task.detached(priority: .utility) {
            do {
                try SteamReleaseCoordinator.synchronize()
                await MainActor.run { InstallGate.shared.refresh() }
            } catch {
                AppLog.write("Steam synchronization failed: \(error.localizedDescription)", category: "install")
                await MainActor.run {
                    if case .notInstalled = SteamInstaller.status(),
                       SteamInstaller.deployedDylibVersion() != nil {
                        // Steam replaced itself and macOS would not let us write. The alert
                        // names the switch that unblocks it.
                        presentAppManagementAlert()
                    } else {
                        presentAlert("Steam setup needs attention", error.localizedDescription, style: .warning)
                    }
                }
            }
            // Launch-options repair can stop and reopen Steam too. Keep it
            // behind bundle synchronization so the two maintenance paths
            // cannot race while replacing or restarting the client. It also
            // runs after a failed sync so an unrelated stale option is handled.
            await LaunchOptionsRepair.run()
        }
        // Steam keeps its own generated copy of NotProton's runner. An older tool
        // splits a game path with spaces, so repair it on every start.
        _ = CompatibilityRunner.ensure()
        // Wine's lsteamclient looks for the client's bridge beside the support
        // folder; a Steam update or a fresh Steam install leaves it missing, and a
        // game that loads the client API then dies before its first frame.
        _ = SteamInstaller.ensureClientBridge()

        // A game that went back to a native launch keeps NotProton's Windows-only
        // launch options, and Steam's macOS client cannot run them: the game stops
        // with "OS error 260" and no other sign of why. They are cleared here, at
        // the one moment Steam is not holding its own copy of them.
        buildMenu()
        observeFixesHandoff()
        observeOnlineFixInstallHandoff()

        mainVC = MainViewController(store: store)
        // The SwiftUI shell (MainViewController) owns the title and toolbar, and draws
        // the frosted background under the full-size title bar.
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = appName
        window.tabbingMode = .disallowed
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = true
        window.contentViewController = mainVC

        window.isRestorable = false
        // Big enough that the sidebar and every page always fit.
        window.contentMinSize = NSSize(width: 900, height: 640)

        window.autorecalculatesKeyViewLoop = true
        window.identifier = NSUserInterfaceItemIdentifier("MacsteamMainWindow")

        window.setFrameAutosaveName("MacsteamMainWindow.glass")
        if !window.setFrameUsingName(window.frameAutosaveName) {
            window.setContentSize(NSSize(width: 1120, height: 760))
            window.center()
        }

        window.makeKeyAndOrderFront(nil)
        // Initialise MacGameFix's shared model with the window, not while a sidebar
        // click is building its page; the page starts its first scan from onAppear.
        MacGameFixEmbed.warmUp()
        // First launch: ask which sign-in the person uses (Hubcap or LuaTools),
        // pick it as the Lua source, and ask them to sign in to it.
        FirstRunSignIn.askIfNeeded()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidBecomeActive(_ notification: Notification) {
        consumeFixesRequest()
        OnlineFixInstallHandoff.consumePending()
    }

    /// The Steam store page cannot install a fix (it runs in a windowless helper), so it
    /// leaves a request for the game here; see FixesHandoff.
    private func observeFixesHandoff() {
        DistributedNotificationCenter.default.addObserver(
            forName: FixesHandoff.notification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.consumeFixesRequest() }
        }
    }

    /// The Steam store card runs in the headless store bridge and cannot show the
    /// install progress. It leaves a request here; the windowed app performs the
    /// install and relays progress to the card.
    private func observeOnlineFixInstallHandoff() {
        DistributedNotificationCenter.default().addObserver(
            forName: OnlineFixInstallHandoff.notification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in OnlineFixInstallHandoff.consumePending() }
        }
        DispatchQueue.main.async {
            OnlineFixInstallHandoff.consumePending()
        }
        // Distributed notifications are not reliable while the app is in the
        // background (App Nap can defer them). Poll the handoff directory too,
        // so a Store install starts immediately instead of waiting for the user
        // to bring macSteam to the foreground again.
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(400),
                       repeating: .milliseconds(500), leeway: .milliseconds(100))
        timer.setEventHandler {
            Task { @MainActor in OnlineFixInstallHandoff.consumePending() }
        }
        onlineFixHandoffTimer = timer
        timer.resume()
    }

    /// The OnlineFix Manager owns the routing macSteam's dylib applies at a game's
    /// launch: its list and toggles are copied into config.yaml whenever they change.
    private func installOnlineFixRouting() {
        OnlineFixRouting.didChange = { [weak self] entries in
            self?.scheduleOnlineFixRouting(entries)
        }
        OnlineFixLaunchOptions.installBridge()
        OnlineFixEmbed.pushRouting()
    }

    private func scheduleOnlineFixRouting(_ entries: [RoutingEntry]) {
        onlineFixRoutingGeneration += 1
        let generation = onlineFixRoutingGeneration
        onlineFixRoutingTask?.cancel()
        onlineFixRoutingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // If Steam is still starting, retry briefly so an unowned title is
            // auto-added while a Family-shared one stays untouched.
            _ = try? await OnlineFixRoutingBridge.apply(entries, to: self.store, retries: 5)
            guard generation == self.onlineFixRoutingGeneration else { return }
        }
    }

    private func consumeFixesRequest() {
        guard let appID = FixesHandoff.takeRequest() else { return }
        // After this run-loop turn, so a window that is still being shown does not then
        // fall back to the default pane.
        DispatchQueue.main.async { [weak self] in
            self?.mainVC?.openFixes(appID: appID)
        }
    }

    @objc private func checkForUpdatesMenu() {
        updaterManager.checkForUpdates()
    }

    private func enforceSingleInstance() -> Bool {
        guard let me = Bundle.main.bundleIdentifier else { return false }
        var others = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == me && $0.processIdentifier != getpid() &&
                $0.activationPolicy == .regular
        }
        // MacGameFix's menu-bar agent runs from this same bundle ("MacsteamApp
        // --mgf-agent") and can register as a regular app while it starts, before
        // it makes itself a menu-bar app. It is not another macSteam.
        others.removeAll { isBackgroundHelper($0.processIdentifier) }
        guard let existing = others.first else { return false }
        existing.activate(options: [.activateAllWindows])
        NSApp.terminate(nil)
        return true
    }

    private func isBackgroundHelper(_ pid: pid_t) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-p", "\(pid)", "-o", "command="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        let command = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return command.contains("--mgf-agent") || command.contains("--hubcap-store-bridge")
    }

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About \(appName)",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Check for Updates…",
                        action: #selector(checkForUpdatesMenu),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        let servicesMenu = NSMenu()
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(withTitle: "Services", action: nil, keyEquivalent: "").submenu = servicesMenu
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide \(appName)",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others",
                        action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All",
                        action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit \(appName)",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Import Zip…",
                         action: #selector(MainViewController.importZip), keyEquivalent: "i").target = nil
        fileMenu.addItem(.separator())
        let removeItem = fileMenu.addItem(withTitle: "Remove",
                         action: Selector(("removeApps:")), keyEquivalent: String(UnicodeScalar(NSDeleteCharacter)!))
        removeItem.keyEquivalentModifierMask = [.command]
        removeItem.target = nil
        fileMenuItem.submenu = fileMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize",
                           action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom",
                           action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        let helpMenuItem = NSMenuItem()
        mainMenu.addItem(helpMenuItem)
        let helpMenu = NSMenu(title: "Help")
        helpMenuItem.submenu = helpMenu
        NSApp.helpMenu = helpMenu

        NSApplication.shared.mainMenu = mainMenu
    }
}
