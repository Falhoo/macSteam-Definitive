// Settings page: Lua source, LuaTools sign-in, Steam UI toggles and updates.
// Logic ported from the Settings section of ConfigViewController.
import AppKit
import Combine
import GlassUI
import MacGameFixKit
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    let store: ConfigStore

    @Published private(set) var provider = LuaProvider.current
    @Published private(set) var hideWhatsNew = false
    @Published private(set) var hideCloudErrors = false
    @Published private(set) var autoCheckForUpdates = false
    @Published private(set) var autoDownloadUpdates = false
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var updateState = UpdaterManager.State.idle
    @Published private(set) var accountText = "Not signed in"
    @Published private(set) var isSignedIn = false
    @Published private(set) var isAuthBusy = false
    @Published private(set) var mgf = MacGameFixEmbed.UpdateSettings()
    let mgfModes = MacGameFixEmbed.updateModeChoices

    private var subscriptions: Set<AnyCancellable> = []
    /// The MacGameFix model is only made once the Settings page is looked at
    /// (MacGameFixEmbed), so a launch does not read MacGameFix's state.
    private var mgfWatching = false

    init(store: ConfigStore) {
        self.store = store
        NotificationCenter.default.publisher(for: LuaProvider.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.provider = LuaProvider.current }
            .store(in: &subscriptions)
        UpdaterManager.shared.$canCheckForUpdates
            .receive(on: DispatchQueue.main)
            .sink { [weak self] can in self?.canCheckForUpdates = can }
            .store(in: &subscriptions)
        UpdaterManager.shared.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in self?.updateState = state }
            .store(in: &subscriptions)
        reload()
    }

    /// Re-reads everything; also called when another page changes config.yaml.
    func reload() {
        provider = LuaProvider.current
        hideWhatsNew = store.config.hideWhatsNew
        hideCloudErrors = store.config.hideCloudErrors
        autoCheckForUpdates = UpdaterManager.shared.automaticallyChecksForUpdates
        autoDownloadUpdates = UpdaterManager.shared.automaticallyDownloadsUpdates
        if mgfWatching { refreshMacGameFix() }
        refreshLuaToolsAuth()
    }

    // MARK: MacGameFix

    /// Called when the Settings page appears: reads MacGameFix's state and follows
    /// it while the page is open (the agent's checks, an update taken, a switch).
    func watchMacGameFix() {
        mgf = MacGameFixEmbed.updateSettings()
        guard !mgfWatching else { return }
        mgfWatching = true
        MacGameFixEmbed.settingsChanged
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMacGameFix() }
            .store(in: &subscriptions)
    }

    func refreshMacGameFix() {
        guard mgfWatching else { return }
        mgf = MacGameFixEmbed.updateSettings()
    }

    func setMacGameFixAgent(_ on: Bool) {
        MacGameFixEmbed.setMenuBarAgent(on)
        refreshMacGameFix()
    }

    func setMacGameFixUpdateMode(_ id: String) {
        MacGameFixEmbed.setUpdateMode(id)
        refreshMacGameFix()
    }

    func checkMacGameFixUpdates() {
        MacGameFixEmbed.updateNow()
        refreshMacGameFix()
    }

    var macGameFixDetail: String {
        if mgf.busy { return "Looking for updates…\n" + mgf.catalogLines }
        var lines = [mgf.catalogLines]
        if let last = mgf.lastLook {
            lines.append("Last looked: " + last.formatted(date: .abbreviated, time: .shortened))
        } else {
            lines.append("Not looked for updates yet.")
        }
        if mgf.hasNotice { lines.append(mgf.noticeLine) }
        else if !mgf.updateLine.isEmpty { lines.append(mgf.updateLine) }
        return lines.joined(separator: "\n")
    }

    var macGameFixModeDetail: String {
        switch mgf.modeID {
        case "off": "MacGameFix does not look for new fixes, Wine modules or plugins."
        case "ask": "New fixes, Wine modules and plugins are offered first, \(mgf.looksEvery)."
        default: "New fixes, Wine modules and plugins are taken as they come, \(mgf.looksEvery)."
        }
    }

    // MARK: Lua source

    func setProvider(_ provider: LuaProvider) {
        LuaProvider.current = provider   // posts didChange, which updates `provider`
    }

    func toggleLuaToolsSignIn() {
        guard !isAuthBusy else { return }
        isAuthBusy = true
        Task { [weak self] in
            defer {
                self?.isAuthBusy = false
                self?.refreshLuaToolsAuth()
            }
            if await LuaToolsAuth.shared.isSignedIn() {
                await LuaToolsAuth.shared.signOut()
                return
            }
            do {
                _ = try await LuaToolsAuth.shared.signIn()
                NSApp.activate(ignoringOtherApps: true)
            } catch {
                presentAlert("Couldn’t sign in with Discord", error.localizedDescription, style: .warning)
            }
        }
    }

    private func refreshLuaToolsAuth() {
        Task { [weak self] in
            let signedIn = await LuaToolsAuth.shared.isSignedIn()
            let label = await LuaToolsAuth.shared.accountLabel()
            self?.isSignedIn = signedIn
            self?.accountText = label.map { "Signed in as \($0)" } ?? "Not signed in"
        }
    }

    // MARK: Toggles

    func setHideWhatsNew(_ on: Bool) {
        persisting { try store.setHideWhatsNew(on) }
        hideWhatsNew = store.config.hideWhatsNew
    }

    func setHideCloudErrors(_ on: Bool) {
        persisting { try store.setHideCloudErrors(on) }
        hideCloudErrors = store.config.hideCloudErrors
    }

    func setAutoCheckForUpdates(_ on: Bool) {
        UpdaterManager.shared.automaticallyChecksForUpdates = on
        autoCheckForUpdates = UpdaterManager.shared.automaticallyChecksForUpdates
    }

    func setAutoDownloadUpdates(_ on: Bool) {
        UpdaterManager.shared.automaticallyDownloadsUpdates = on
        autoDownloadUpdates = UpdaterManager.shared.automaticallyDownloadsUpdates
    }

    func checkForUpdates() {
        UpdaterManager.shared.checkForUpdates()
    }

    /// The Updates section's row: what the corner badge is showing, in words.
    var updaterTitle: String {
        switch updateState {
        case .idle: "Check for Updates"
        case .checking: "Looking for updates…"
        case .upToDate: "macSteam is up to date"
        case .available(let version): "Update \(version) available"
        case .downloading(let version): "Downloading \(version)…"
        case .ready(let version): "Update \(version) ready"
        case .failed: "Update check failed"
        }
    }

    var updaterDetail: String {
        switch updateState {
        case .idle: "The badge in the corner of the window checks in the background."
        case .checking: "Asking GitHub for the latest release."
        case .upToDate: "There is no newer macSteam than this build."
        case .available: "Fetching it now; it installs when you quit macSteam."
        case .downloading: "Downloading in the background. The app keeps working."
        case .ready: "Quit macSteam and the update is installed, then it reopens."
        case .failed(let why): why
        }
    }

    var updaterButton: String {
        switch updateState {
        case .available, .downloading, .ready: "Restart to Update…"
        default: "Check for Updates…"
        }
    }

    private func persisting(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            NSSound.beep()
            presentAlert("Couldn’t save config", error.localizedDescription, style: .warning)
        }
    }
}

struct SettingsPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        PageScroll(maxWidth: 680) {
            PageHeader(title: "Settings")

            GlassSection(title: "Lua Source") {
                GlassRow(
                    title: "Lua source",
                    subtitle: "Where the Steam store button gets Lua and manifests. Applies immediately. Hubcap uses the API key from the Hubcap tab."
                ) {
                    Picker("Lua source", selection: Binding(get: { model.provider },
                                                            set: { model.setProvider($0) })) {
                        ForEach(LuaProvider.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                RowDivider()
                GlassRow(title: "LuaTools / Discord", subtitle: "Required when LuaTools is the Lua source.") {
                    HStack(spacing: 10) {
                        Text(model.accountText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 170, alignment: .trailing)
                        Group {
                            if model.isAuthBusy {
                                Button("Waiting for Discord…") {}
                                    .buttonStyle(.glass)
                                    .disabled(true)
                            } else if model.isSignedIn {
                                Button("Sign Out") { model.toggleLuaToolsSignIn() }
                                    .buttonStyle(.glass)
                            } else {
                                Button("Sign in with Discord") { model.toggleLuaToolsSignIn() }
                                    .buttonStyle(.glassProminent)
                            }
                        }
                        .transition(.blurReplace)
                    }
                    .animation(.snappy, value: model.isSignedIn)
                    .animation(.snappy, value: model.isAuthBusy)
                }
            }

            GlassSection(title: "General") {
                GlassRow(title: "Hide What's New shelf") {
                    Toggle("Hide What's New shelf", isOn: Binding(get: { model.hideWhatsNew },
                                                                  set: { model.setHideWhatsNew($0) }))
                        .labelsHidden()
                }
                RowDivider()
                GlassRow(
                    title: "Hide Steam Cloud errors",
                    subtitle: "Hide error indicators and notifications; skip launch warnings. Cloud sync stays on. Restart Steam to apply."
                ) {
                    Toggle("Hide Steam Cloud errors", isOn: Binding(get: { model.hideCloudErrors },
                                                                    set: { model.setHideCloudErrors($0) }))
                        .labelsHidden()
                }
            }

            GlassSection(title: "MacGameFix") {
                GlassRow(
                    title: "Run from the menu bar",
                    subtitle: "MacGameFix's background agent: puts a kept fix back after Steam updates or "
                        + "verifies a game, and keeps the fixes up to date while macSteam is closed."
                ) {
                    Toggle("Run from the menu bar", isOn: Binding(get: { model.mgf.agentOn },
                                                                  set: { model.setMacGameFixAgent($0) }))
                        .labelsHidden()
                }
                RowDivider()
                GlassRow(title: "Updates", subtitle: model.macGameFixModeDetail) {
                    Picker("Updates", selection: Binding(get: { model.mgf.modeID },
                                                         set: { model.setMacGameFixUpdateMode($0) })) {
                        ForEach(model.mgfModes) { Text($0.label).tag($0.id) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                RowDivider()
                GlassRow(title: "MacGameFix \(model.mgf.appVersion)", subtitle: model.macGameFixDetail) {
                    Button("Check Now") { model.checkMacGameFixUpdates() }
                        .buttonStyle(.glass)
                        .disabled(model.mgf.busy)
                }
            }

            GlassSection(title: "macSteam Updates") {
                GlassRow(title: "Automatically check for updates",
                         subtitle: "macSteam itself, and with it the NotProton build it ships. "
                             + "MacGameFix's fixes and plugins update in the MacGameFix section above.") {
                    Toggle("Automatically check for updates",
                           isOn: Binding(get: { model.autoCheckForUpdates },
                                         set: { model.setAutoCheckForUpdates($0) }))
                        .labelsHidden()
                }
                RowDivider()
                GlassRow(title: "Download and install updates automatically",
                         subtitle: "A new version is fetched in the background and installed when "
                             + "you quit macSteam. The badge in the window's corner says where it is.") {
                    Toggle("Download and install updates automatically",
                           isOn: Binding(get: { model.autoDownloadUpdates },
                                         set: { model.setAutoDownloadUpdates($0) }))
                        .labelsHidden()
                }
                RowDivider()
                GlassRow(title: model.updaterTitle, subtitle: model.updaterDetail) {
                    Button(model.updaterButton) { model.checkForUpdates() }
                        .buttonStyle(.glass)
                        .disabled(!model.canCheckForUpdates && model.updaterButton != "Restart to Update…")
                }
            }
        }
        .toggleStyle(.switch)
        .onAppear {
            model.reload()
            model.watchMacGameFix()
        }
    }
}
