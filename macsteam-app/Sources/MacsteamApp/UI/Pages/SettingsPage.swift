// Settings page: Lua source, LuaTools sign-in, Hubcap API key, Steam UI toggles and updates.
// Logic ported from the Settings section of ConfigViewController.
import AppKit
import Combine
import GlassUI
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    let store: ConfigStore
    let steamLibrary: SteamLibraryModel

    @Published private(set) var provider = LuaProvider.current
    @Published private(set) var currency = StoreCurrency.current
    @Published private(set) var hideWhatsNew = false
    @Published private(set) var hideCloudErrors = false
    @Published private(set) var autoCheckForUpdates = false
    @Published private(set) var autoDownloadUpdates = false
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var updateState = UpdaterManager.State.idle
    @Published private(set) var accountText = "Not signed in"
    @Published private(set) var isSignedIn = false
    @Published private(set) var isAuthBusy = false
    @Published var hubcapKeyInput = ""
    @Published private(set) var hubcapConnected = false
    @Published private(set) var hubcapBusy = false
    @Published private(set) var hubcapMessage = ""
    @Published private(set) var hubcapError = false

    private var subscriptions: Set<AnyCancellable> = []

    init(store: ConfigStore, steamLibrary: SteamLibraryModel = SteamLibraryModel()) {
        self.store = store
        self.steamLibrary = steamLibrary
        steamLibrary.updateExcludedAppIDs(SteamLibraryModel.macSteamAddedAppIDs(from: store.config))
        NotificationCenter.default.publisher(for: LuaProvider.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.provider = LuaProvider.current }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: StoreCurrency.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.currency = StoreCurrency.current }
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
        currency = StoreCurrency.current
        hideWhatsNew = store.config.hideWhatsNew
        hideCloudErrors = store.config.hideCloudErrors
        autoCheckForUpdates = UpdaterManager.shared.automaticallyChecksForUpdates
        autoDownloadUpdates = UpdaterManager.shared.automaticallyDownloadsUpdates
        steamLibrary.updateExcludedAppIDs(SteamLibraryModel.macSteamAddedAppIDs(from: store.config))
        refreshLuaToolsAuth()
    }

    // MARK: Lua source

    func setProvider(_ provider: LuaProvider) {
        LuaProvider.current = provider   // posts didChange, which updates `provider`
    }

    // MARK: Store

    /// Store page prices convert from USD into this currency. Picked currencies
    /// need exchange rates; Settings appearing starts a refresh when they are
    /// missing or older than 12 hours (repeated calls don't refetch).
    func setCurrency(_ currency: StoreCurrency) {
        StoreCurrency.current = currency   // posts didChange, which updates `currency`
    }

    func refreshStoreRates() {
        Task { await StoreCurrencyModel.shared.refreshRates() }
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

    // MARK: Hubcap API key

    /// Reads the Keychain off the main thread; called when Settings appears, not at
    /// launch, so an ad-hoc rebuild's keychain prompt can never block startup.
    func refreshHubcapStatus() {
        guard !hubcapBusy else { return }
        Task { [weak self] in
            let connected = await Task.detached(priority: .utility) {
                HubcapCredentialStore.apiKey != nil
            }.value
            guard let self, !self.hubcapBusy else { return }
            self.hubcapConnected = connected
        }
    }

    func openHubcapAPIKeys() {
        NSWorkspace.shared.open(HubcapClient.apiKeysURL)
    }

    func connectHubcapKey() {
        guard !hubcapBusy else { return }
        let raw = hubcapKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let key = HubcapCredentialStore.validatedKey(raw) else {
            hubcapMessage = "That is not a Hubcap API key. Keys start with smm_ and are 96 hex digits."
            hubcapError = true
            return
        }
        hubcapBusy = true
        hubcapMessage = "Checking API key…"
        hubcapError = false
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await HubcapClient().userStats(apiKey: key)
                try HubcapCredentialStore.save(key)
                self.hubcapBusy = false
                self.hubcapConnected = true
                self.hubcapKeyInput = ""
                self.hubcapMessage = "Connected to Hubcap."
                self.hubcapError = false
            } catch {
                self.hubcapBusy = false
                self.hubcapConnected = HubcapCredentialStore.apiKey != nil
                self.hubcapMessage = error.localizedDescription
                self.hubcapError = true
            }
        }
    }

    func removeHubcapKey() {
        guard !hubcapBusy else { return }
        do {
            try HubcapCredentialStore.remove()
            hubcapConnected = false
            hubcapKeyInput = ""
            hubcapMessage = "Hubcap API key removed."
            hubcapError = false
        } catch {
            hubcapMessage = "Could not remove the Hubcap API key: \(error.localizedDescription)"
            hubcapError = true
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
    @ObservedObject var steamLibrary: SteamLibraryModel

    var body: some View {
        PageScroll(maxWidth: 680) {
            PageHeader(title: "Settings")

            GlassSection(title: "Lua Source") {
                GlassRow(
                    title: "Lua source",
                    subtitle: "Where the Store page gets Lua and manifests. The Store follows this selection; applies immediately. LuaTools uses Discord sign-in; Hubcap uses the API key below."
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
                RowDivider()
                GlassRow(
                    title: "Hubcap / API key",
                    subtitle: model.hubcapConnected
                        ? "Connected. Your Hubcap API key is stored in the Keychain."
                        : "Required when Hubcap is the Lua source. Paste your smm_ API key here.",
                    status: model.hubcapConnected ? .ok : nil
                ) {
                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 8) {
                            InsetSecureField(prompt: "Hubcap API key", text: $model.hubcapKeyInput) {
                                model.connectHubcapKey()
                            }
                            .frame(width: 170)
                            Button(model.hubcapBusy ? "Checking…" : (model.hubcapConnected ? "Save Key" : "Connect")) {
                                model.connectHubcapKey()
                            }
                            .buttonStyle(.glassProminent)
                            .disabled(model.hubcapBusy
                                      || model.hubcapKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            if model.hubcapConnected {
                                Button("Remove") { model.removeHubcapKey() }
                                    .buttonStyle(.glass)
                                    .disabled(model.hubcapBusy)
                            }
                        }
                        HStack(spacing: 10) {
                            Button("Get API key…") { model.openHubcapAPIKeys() }
                                .buttonStyle(.link)
                                .font(.caption)
                            if !model.hubcapMessage.isEmpty {
                                Text(model.hubcapMessage)
                                    .font(.caption)
                                    .foregroundStyle(model.hubcapError ? Color.orange : Color.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                        .frame(maxWidth: 330, alignment: .trailing)
                    }
                }
            }

            GlassSection(title: "Store") {
                GlassRow(
                    title: "Store currency",
                    subtitle: "Steam Store prices are converted from USD to this currency."
                ) {
                    Picker("Store currency", selection: Binding(get: { model.currency },
                                                                set: { model.setCurrency($0) })) {
                        ForEach(StoreCurrency.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
            }

            GlassSection(title: "Steam Library") {
                GlassRow(
                    title: "Steam username",
                    subtitle: "Shown in Games → Your Games as owned games only. macSteam tries SteamDB first and falls back to the Steam client signed in as this account when SteamDB blocks the request.",
                    status: steamLibrary.snapshot != nil ? .ok : nil
                ) {
                    VStack(alignment: .trailing, spacing: 8) {
                        HStack(spacing: 8) {
                            InsetField(prompt: "Steam username or profile URL",
                                       text: $steamLibrary.usernameInput)
                                .frame(width: 200)
                                .onSubmit { steamLibrary.load() }
                            Button(steamLibrary.snapshot == nil ? "Load" : "Refresh",
                                   systemImage: "arrow.down.circle") {
                                steamLibrary.load()
                            }
                            .buttonStyle(.glassProminent)
                            .disabled(!steamLibrary.canLoad)
                        }
                        if steamLibrary.isLoading {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(steamLibrary.statusMessage ?? "Loading your Steam library…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else if let error = steamLibrary.errorMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if let status = steamLibrary.statusMessage {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: 330, alignment: .trailing)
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

            GlassSection(title: "macSteam Updates") {
                GlassRow(title: "Automatically check for updates",
                         subtitle: "macSteam itself, and with it the NotProton build it ships. "
                             + "MacGameFix's fixes, Wine modules and plugins keep themselves up to date.") {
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
            steamLibrary.appearing()
            model.refreshHubcapStatus()
            model.refreshStoreRates()
        }
    }
}
