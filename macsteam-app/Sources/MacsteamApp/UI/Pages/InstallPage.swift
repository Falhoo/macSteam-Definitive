// Install page: macSteam's install state and the Install / Uninstall / update-block actions.
// Logic ported from the old InstallViewController.
import AppKit
import MacGameFixKit
import NotProtonApp
import GlassUI
import SwiftUI

@MainActor
final class InstallModel: ObservableObject {
    @Published private(set) var symbol = "questionmark"
    @Published private(set) var tint: Color?
    @Published private(set) var headline = ""
    @Published private(set) var detail = ""
    @Published private(set) var installTitle = "Install"
    @Published private(set) var canInstall = false
    @Published private(set) var canUninstall = false
    @Published private(set) var canOpenSteam = false
    @Published private(set) var isBusy = false
    /// The NotProton plugins line after an install, shown on the page until the next one.
    @Published private(set) var pluginsNote = ""
    @Published private(set) var pluginsNeedAttention = false
    /// The CrossOver offer, while the sheet that warns about it is up.
    @Published var crossOverOffer: CrossOverOffer?

    private var crossOverAnswers: CheckedContinuation<CrossOverInstaller.Channel?, Never>?
    private var progressToken = 0

    private var bundledDylib: URL? {
        Bundle.main.url(forResource: "macsteam", withExtension: "dylib")
    }

    // MARK: Status

    func refresh() {
        guard !isBusy else { return }
        let status = SteamInstaller.status()

        let summary = summarize(status: status)
        symbol = summary.tone.glassSymbol
        tint = summary.tone.glassTint
        headline = summary.headline
        detail = summary.detail

        switch status {
        case .installed:
            installTitle = "Reinstall"
            canUninstall = true
            canOpenSteam = true
        case .outdated:
            installTitle = "Update"
            canUninstall = true
            canOpenSteam = true
        case .needsOnlineFix:
            installTitle = "Install OnlineFix"
            canUninstall = true
            canOpenSteam = true
        case .notInstalled:
            installTitle = "Install"
            canUninstall = false
            canOpenSteam = true
        case .foreign:
            installTitle = "Install"
            canUninstall = true
            canOpenSteam = true
        case .steamMissing:
            installTitle = "Install"
            canUninstall = false
            canOpenSteam = false
        }

        canInstall = bundledDylib != nil && status != .steamMissing
        // The sidebar's other tabs follow this.
        InstallGate.shared.refresh()
    }

    private func summarize(status: SteamInstaller.Status)
        -> (tone: StatusTone, headline: String, detail: String) {
        switch status {
        case .steamMissing:
            return (.bad, "Steam not found",
                    "Steam isn't in your Applications folder. Install it from Valve, then come back.")
        case .installed:
            return (.ok, "Installed", "")
        case .outdated(let bundled, let deployed):
            return (.warn, "Update available",
                    "A newer dylib is bundled (v\(bundled)). The installed version is v\(deployed). Click Update to apply it.")
        case .needsOnlineFix:
            return (.warn, "OnlineFix needs installing",
                    "macSteam is installed, but this build ships OnlineFix as its own dylib and Steam isn't loading it yet. Click Install OnlineFix.")
        case .notInstalled, .foreign:
            return (.ok, "Ready to install", "Steam is present. Click Install to patch it.")
        }
    }

    // MARK: Actions

    func install() {
        guard let dylib = bundledDylib else { return }
        guard InstallPermissionCheck.confirmBeforeInstall() else { return }
        Task { @MainActor in
            switch MacCrab.status() {
            case .unsupported(let version):
                await promptVersionFix(currentBuild: version, dylib: dylib)
            default:
                // Only OnlineFix is missing: install it without reinstalling NotProton.
                if SteamInstaller.status() == .needsOnlineFix {
                    runBusy(verb: "Installing OnlineFix",
                            detail: "Adding OnlineFix to the existing macSteam install.") { progress in
                        try SteamInstaller.install(sourceDylib: dylib) { message in
                            progress(InstallModel.macSteamStage(message))
                        }
                    }
                    return
                }
                await runInstall(dylib: dylib, pinFirst: false)
            }
        }
    }

    private func promptVersionFix(currentBuild: String, dylib: URL) async {
        let tooOld = Int(currentBuild).flatMap { current in
            Int(MacCrab.supportedVersion).map { current < $0 }
        } ?? false
        let alert = NSAlert()
        alert.alertStyle = .warning
        if tooOld {
            alert.messageText = "Steam version is older than the supported version"
            alert.informativeText = "Your Steam client is on a build of Steam that is older "
                + "than the build that macSteam supports. This installer will upgrade Steam "
                + "to the supported version and install macSteam on it."
            alert.addButton(withTitle: "Update and Install")
        } else {
            alert.messageText = "Steam version is newer than the supported version!"
            alert.informativeText = "Your Steam client is on a build of Steam that is newer "
                + "than the build that macSteam supports! This installer will downgrade Steam "
                + "to the supported version and install macSteam on it."
            alert.addButton(withTitle: "Downgrade and Install")
        }
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            await runInstall(dylib: dylib, pinFirst: true)
        }
    }

    // CrossOver first, because NotProton will not install without it: activate what is
    // there, or download it when there is none and the player says yes.
    private func runInstall(dylib: URL, pinFirst: Bool) async {
        switch CrossOverCrack.locate() {
        case .installed:
            installNotProton(dylib: dylib, pinFirst: pinFirst)
        case .unactivated:
            await activateCrossOver()
            guard CrossOverCrack.isInstalled(CrossOverCrack.locate()) else {
                refresh()
                if confirm("CrossOver could not be activated",
                           "NotProton needs CrossOver. You can fix this by opening CrossOver once and trying again.",
                           confirmTitle: "Install macSteam Only") {
                    installNotProton(dylib: dylib, pinFirst: pinFirst)
                }
                return
            }
            installNotProton(dylib: dylib, pinFirst: pinFirst)
        case .missing:
            let other = CrossOverCrack.variants(in: CrossOverCrack.searchDirectories).first
            let nearby = other.map {
                "There is already \($0.deletingPathExtension().lastPathComponent) on this Mac. macSteam "
                    + "installs vanilla CrossOver beside it and leaves that copy alone."
            }
            guard let channel = await askCrossOver(nearby: nearby) else { return }
            await runCrossOverDownload(channel: channel)
            guard CrossOverCrack.isInstalled(CrossOverCrack.locate()) else {
                refresh()
                if confirm("CrossOver could not be installed",
                           "NotProton needs CrossOver to run Windows games. You can install it yourself and try "
                              + "again, or install macSteam without it.",
                           confirmTitle: "Install macSteam Only") {
                    installNotProton(dylib: dylib, pinFirst: pinFirst)
                }
                return
            }
            installNotProton(dylib: dylib, pinFirst: pinFirst)
        }
    }

    /// The warning screen, and its answer: the sheet says what CrossOver is for and
    /// that a licence is still what buys it, then asks Preview or Normal before
    /// anything is downloaded.
    private func askCrossOver(nearby: String?) async -> CrossOverInstaller.Channel? {
        await withCheckedContinuation { continuation in
            crossOverAnswers = continuation
            crossOverOffer = CrossOverOffer(nearby: nearby) { [weak self] channel in
                self?.answerCrossOver(channel)
            }
        }
    }

    /// The sheet's answer, once: a dismissed sheet is a cancel.
    func answerCrossOver(_ channel: CrossOverInstaller.Channel?) {
        guard let waiting = crossOverAnswers else { return }
        crossOverAnswers = nil
        crossOverOffer = nil
        waiting.resume(returning: channel)
    }

    /// CrossOver's own steps are async: the download is a progress-reporting wait, and
    /// activation shells out to the bundled script. Both run in a Task that reports
    /// stages into the page's detail line.
    private func activateCrossOver() async {
        setWorking("Activating CrossOver…")
        do {
            try await CrossOverCrack.install { message in
                Task { @MainActor in self.detail = message }
            }
        } catch {
            presentAlert("CrossOver could not be activated", error.localizedDescription, style: .warning)
        }
        isBusy = false
        refresh()
    }

    private func runCrossOverDownload(channel: CrossOverInstaller.Channel) async {
        let version = CrossOverInstaller.version(for: channel)
        setWorking("Downloading CrossOver…",
                   detail: channel == .preview
                       ? "CrossOver Preview requires a CodeWeavers sign-in. This takes a few minutes."
                       : "Latest stable CrossOver from CodeWeavers. This takes a few minutes.")
        do {
            try await CrossOverCrack.install(version: version) { message in
                Task { @MainActor in self.detail = message }
            }
        } catch {
            presentAlert("CrossOver could not be installed", error.localizedDescription, style: .warning)
        }
        isBusy = false
        refresh()
    }

    /// Installs or activates CrossOver on its own, from the Install page. The prompt
    /// matches the one NotProton's Status page shows.
    func installCrossOver() {
        guard !isBusy else { return }
        let present = CrossOverInstaller.installedApplication != nil
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = present
            ? "Install the latest CrossOver again?"
            : "Install CrossOver?"
        alert.informativeText = CrossOverInstaller.purchaseMessage
        alert.addButton(withTitle: present ? "Install Again…" : "Download CrossOver…")
        alert.addButton(withTitle: "Buy CrossOver…")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            break
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(URL(string: "https://www.codeweavers.com/store")!)
            return
        default:
            return
        }

        guard let channel = CrossOverInstaller.askChannel(present: present) else { return }
        let version = CrossOverInstaller.version(for: channel)
        Task { @MainActor in
            switch CrossOverCrack.locate() {
            case .unactivated(let app):
                setWorking("Activating CrossOver…")
                do {
                    try await CrossOverInstaller.crack(target: app) { message in
                        Task { @MainActor in self.detail = message }
                    }
                } catch {
                    presentAlert("CrossOver could not be activated", error.localizedDescription, style: .warning)
                }
            case .installed, .missing:
                setWorking("Installing CrossOver…",
                           detail: channel == .preview
                               ? "CrossOver Preview requires a CodeWeavers sign-in."
                               : "Latest stable CrossOver from CodeWeavers. This takes a few minutes.")
                do {
                    _ = try await CrossOverInstaller.install(version: version) { message in
                        Task { @MainActor in self.detail = message }
                    }
                } catch {
                    presentAlert("CrossOver could not be installed", error.localizedDescription, style: .warning)
                }
            }
            isBusy = false
            refresh()
        }
    }

    // NotProton goes in first (it sets up Steam and the CrossOver tool), then macSteam is
    // added alongside it. Both dylibs end up in Steam's injection list.
    private func installNotProton(dylib: URL, pinFirst: Bool) {
        setWorking("Installing NotProton…",
                   detail: "Preparing the NotProton installation and checking Steam components…")
        let token = progressToken
        Task { @MainActor in
            let result = await NotProtonEmbed.installIntoSteam { label in
                let line = InstallModel.notProtonStage(label)
                Task { @MainActor in
                    self.showProgress(line, token: token)
                }
            }
            isBusy = false
            guard result.succeeded else {
                refresh()
                if confirm("NotProton couldn't be installed",
                           result.message + "\n\nYou can fix this on the NotProton > Status page and try again, or install macSteam on its own.",
                           confirmTitle: "Install macSteam Only") {
                    installMacSteam(dylib: dylib, pinFirst: pinFirst)
                }
                return
            }
            installMacSteam(dylib: dylib, pinFirst: pinFirst)
        }
    }

    private func installMacSteam(dylib: URL, pinFirst: Bool) {
        setWorking("Installing macSteam, OnlineFix and CloudRedirect…",
                   detail: "Checking the Steam bundle and preparing the macSteam files…")
        pluginsNote = ""
        pluginsNeedAttention = false
        let token = progressToken
        runInBackground({ [weak self] in
            let report: @Sendable (String) -> Void = { message in
                Task { @MainActor in self?.showProgress(message, token: token) }
            }
            switch SteamInstaller.status() {
            case .installed, .outdated, .needsOnlineFix:
                try SteamInstaller.install(sourceDylib: dylib, progress: report)
            default:
                try MacCrab.ensurePristineBundle { message in
                    report(InstallModel.macSteamStage(message))
                }
                if pinFirst {
                    try MacCrab.pinToSupported { message in
                        report(InstallModel.macSteamStage(message))
                    }
                }
                try SteamInstaller.install(sourceDylib: dylib, progress: report)
            }
            // With the dylibs in, Steam is closed: put MacGameFix's NotProton
            // plugins in too, as MacGameFix's own "Install all" does. NotProton's
            // own app is closed too. A refusal (Steam reopened meanwhile) leaves
            // the dylibs installed and says why.
            report("Checking which NotProton plugins are already installed…")
            let result = MacGameFixEmbed.installAllNotProtonPlugins { message in
                report(message)
            }
            Task { @MainActor [weak self] in
                self?.pluginsNote = result.message
                self?.pluginsNeedAttention = !result.succeeded || !result.warnings.isEmpty
                if self?.pluginsNeedAttention == true {
                    self?.symbol = "exclamationmark.triangle"
                    self?.tint = .orange
                    self?.headline = "macSteam installed with NotProton plugin issues"
                }
            }
        }, completion: { [weak self] _ in
            guard let self else { return }
            self.isBusy = false
            self.refresh()
            if !self.pluginsNote.isEmpty {
                self.detail = self.pluginsNote
                if self.pluginsNeedAttention {
                    self.symbol = "exclamationmark.triangle"
                    self.tint = .orange
                    self.headline = "macSteam installed with NotProton plugin issues"
                }
            }
        })
    }

    func uninstall() {
        guard confirm("Uninstall macSteam and NotProton from Steam?",
                      "This downloads a clean, Valve-signed Steam and replaces the installed one, "
                          + "removing macSteam and the NotProton injection completely. Your NotProton "
                          + "prefixes and CrossOver tool stay on disk. Takes a few minutes.",
                      confirmTitle: "Uninstall") else { return }
        runBusy(verb: "Uninstalling") { progress in try MacCrab.uninstallToStock(progress: progress) }
    }

    func openSteam() {
        NSWorkspace.shared.open(Paths.steamApp)
    }

    // MARK: Busy state

    private func setWorking(_ headline: String, detail: String = "") {
        progressToken &+= 1
        isBusy = true
        symbol = "arrow.triangle.2.circlepath"
        tint = nil
        self.headline = headline
        self.detail = detail
    }

    private func showProgress(_ message: String, token: Int) {
        guard isBusy, token == progressToken else { return }
        detail = message
    }

    /// Turns the installer's stage names into full descriptions for the page.
    nonisolated static func notProtonStage(_ label: String) -> String {
        switch label {
        case "Preparing": return "Preparing the NotProton installation…"
        case "Staging components": return "Staging NotProton components and compatibility tools…"
        case "Checking Steam": return "Checking the Steam installation before installing NotProton…"
        case "Stopping Steam": return "Closing Steam so its files can be updated…"
        case "Installing": return "Installing NotProton components into Steam…"
        case "Installing signatures": return "Installing the Steam signature databases for NotProton…"
        case "Installing components": return "Installing NotProton compatibility components…"
        case "Configuring Steam": return "Configuring Steam to load NotProton and its compatibility tool…"
        case "Signing": return "Signing the updated Steam bundle…"
        case "Finishing up": return "Finishing the NotProton setup…"
        case "Finishing NotProton setup": return "Finalizing NotProton setup and refreshing Steam…"
        case "Setting up compatibility tool": return "Setting up the NotProton compatibility tool with CrossOver…"
        case "Downloading missing components": return "Downloading missing Steam components from Valve…"
        case "Copying CrossOver": return "Copying CrossOver to build the NotProton compatibility tool…"
        case "Patching": return "Patching CrossOver to work with NotProton…"
        case "Installing compatibility tool": return "Installing the NotProton compatibility tool into Steam…"
        case "Extracting": return "Extracting downloaded Steam components…"
        case "Verifying": return "Verifying downloaded Steam components…"
        case "Done": return "Finishing the NotProton setup…"
        default: return ended(label, prefix: "NotProton: ")
        }
    }

    /// Turns MacCrab's short stage labels into full descriptions too.
    nonisolated static func macSteamStage(_ message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Updating the Steam bundle…" }
        switch trimmed {
        case "Quitting Steam": return "Closing Steam so the bundle can be refreshed…"
        case "Downloading a clean Steam from Valve": return "Downloading a clean Steam bundle from Valve…"
        case "Verifying the downloaded Steam": return "Verifying the downloaded Steam bundle…"
        case "Installing the clean Steam": return "Installing the refreshed Steam bundle…"
        case "Unpacking the client": return "Unpacking Steam's client files…"
        default: return ended(trimmed, prefix: "macSteam: ")
        }
    }

    private nonisolated static func ended(_ text: String, prefix: String) -> String {
        if text.hasSuffix("…") || text.hasSuffix(".") { return text }
        if text.hasPrefix("Downloading ") { return text + "…" }
        return prefix + text + "…"
    }

    private func runBusy(verb: String = "Working", detail: String = "",
                         _ work: @escaping @Sendable (@escaping @Sendable (String) -> Void) throws -> Void) {
        setWorking("\(verb)…", detail: detail)
        runInBackground({ [weak self] in
            try work { message in
                Task { @MainActor in self?.detail = message }
            }
        }, completion: { [weak self] _ in
            self?.isBusy = false
            self?.refresh()
        })
    }
}

struct InstallPage: View {
    @ObservedObject var model: InstallModel

    var body: some View {
        HeroPage(symbol: model.symbol, tint: model.tint, title: model.headline,
                 subtitle: model.detail, isBusy: model.isBusy) {
            Button("Open Steam") { model.openSteam() }
                .buttonStyle(.glass)
                .disabled(model.isBusy || !model.canOpenSteam)
            Button("Uninstall", role: .destructive) { model.uninstall() }
                .buttonStyle(.glass)
                .disabled(model.isBusy || !model.canUninstall)
            Button("Install CrossOver…") { model.installCrossOver() }
                .buttonStyle(.glass)
                .disabled(model.isBusy)
            Button(model.installTitle) { model.install() }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.isBusy || !model.canInstall)
        }
        .onAppear { model.refresh() }
        .sheet(item: $model.crossOverOffer, onDismiss: { model.answerCrossOver(nil) }) { offer in
            CrossOverInstallSheet(offer: offer)
        }
    }
}
