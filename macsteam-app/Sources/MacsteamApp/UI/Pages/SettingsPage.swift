// Settings page: Lua source, LuaTools sign-in, Steam UI toggles and updates.
// Logic ported from the Settings section of ConfigViewController.
import AppKit
import Combine
import GlassUI
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    let store: ConfigStore

    @Published private(set) var provider = LuaProvider.current
    @Published private(set) var hideWhatsNew = false
    @Published private(set) var hideCloudErrors = false
    @Published private(set) var familyBypass = false
    @Published private(set) var autoCheckForUpdates = false
    @Published private(set) var autoDownloadUpdates = false
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var updateState = UpdaterManager.State.idle
    @Published private(set) var accountText = "Not signed in"
    @Published private(set) var isSignedIn = false
    @Published private(set) var isAuthBusy = false
    /// NotProton and MacGameFix update independently from their own GitHub
    /// releases (ComponentUpdater.swift).
    @Published private(set) var componentStates: [ComponentUpdater.Component: ComponentUpdater.State] = [:]
    @Published private(set) var componentsChecking = false
    @Published private(set) var componentAutoUpdates = ComponentUpdater.shared.autoUpdates

    private var subscriptions: Set<AnyCancellable> = []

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
        ComponentUpdater.shared.$states
            .receive(on: DispatchQueue.main)
            .sink { [weak self] states in self?.componentStates = states }
            .store(in: &subscriptions)
        ComponentUpdater.shared.$isChecking
            .receive(on: DispatchQueue.main)
            .sink { [weak self] checking in self?.componentsChecking = checking }
            .store(in: &subscriptions)
        reload()
    }

    /// Re-reads everything; also called when another page changes config.yaml.
    func reload() {
        provider = LuaProvider.current
        hideWhatsNew = store.config.hideWhatsNew
        hideCloudErrors = store.config.hideCloudErrors
        familyBypass = store.config.familyBypass
        autoCheckForUpdates = UpdaterManager.shared.automaticallyChecksForUpdates
        autoDownloadUpdates = UpdaterManager.shared.automaticallyDownloadsUpdates
        refreshLuaToolsAuth()
    }

    /// NotProton and MacGameFix follow their own GitHub releases.
    func refreshComponents() async {
        await ComponentUpdater.shared.checkAll(autoInstall: false)
    }

    func componentState(_ c: ComponentUpdater.Component) -> ComponentUpdater.State {
        componentStates[c] ?? ComponentUpdater.shared.state(for: c)
    }

    func updateComponent(_ c: ComponentUpdater.Component) {
        ComponentUpdater.shared.update(c)
    }

    func setComponentAutoUpdates(_ on: Bool) {
        ComponentUpdater.shared.autoUpdates = on
        componentAutoUpdates = on
    }

    func componentDetail(_ c: ComponentUpdater.Component) -> String {
        let state = componentState(c)
        switch state {
        case .current(let version):
            return "\(c.title) \(version) — up to date."
        case .available(let version, let current):
            return "\(c.title) \(version) is available"
                + (current.map { " (installed \($0))" } ?? "") + "."
        case .working(let version):
            return "Downloading and installing \(c.title) \(version)…"
        case .installed(let version):
            return "\(c.title) \(version) is installed. Restart macSteam to load it."
        case .failed(let why):
            return "Couldn’t update \(c.title): \(why)"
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

    func setFamilyBypass(_ on: Bool) {
        persisting { try store.setFamilyBypass(on) }
        familyBypass = store.config.familyBypass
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
                RowDivider()
                GlassRow(
                    title: "Treat family-shared games as owned",
                    subtitle: "Play a game another member of your Steam Family owns without either "
                        + "of you being kicked off, and without the two-minute family-shared timer. "
                        + "It shows up in your library as your own copy. Restart Steam to apply."
                ) {
                    Toggle("Treat family-shared games as owned",
                           isOn: Binding(get: { model.familyBypass },
                                         set: { model.setFamilyBypass($0) }))
                        .labelsHidden()
                }
            }

            GlassSection(title: "Components") {
                ForEach(Array(ComponentUpdater.Component.allCases.enumerated()), id: \.element) { index, component in
                    if index > 0 { RowDivider() }
                    GlassRow(title: component.title, subtitle: model.componentDetail(component)) {
                        switch model.componentState(component) {
                        case .available(let version, _):
                            Button("Update \(component.title) to \(version)") {
                                model.updateComponent(component)
                            }
                            .buttonStyle(.glass)
                        case .working:
                            ProgressView()
                                .controlSize(.small)
                        case .installed:
                            Text("Restart macSteam")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        default:
                            EmptyView()
                        }
                    }
                }
                RowDivider()
                GlassRow(title: "Install component updates automatically",
                         subtitle: "NotProton and MacGameFix are updated from their own GitHub "
                            + "releases when a newer one turns up. macSteam updates separately.") {
                    Toggle("Install component updates automatically",
                           isOn: Binding(get: { model.componentAutoUpdates },
                                         set: { model.setComponentAutoUpdates($0) }))
                        .labelsHidden()
                }
                RowDivider()
                GlassRow(title: "Component updates") {
                    Button(model.componentsChecking ? "Checking…" : "Check Now") {
                        Task { await model.refreshComponents() }
                    }
                    .buttonStyle(.glass)
                    .disabled(model.componentsChecking)
                }
            }

            GlassSection(title: "Updates") {
                GlassRow(title: "Automatically check for updates") {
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
        .onAppear { model.reload() }
        .task { await model.refreshComponents() }
    }
}
