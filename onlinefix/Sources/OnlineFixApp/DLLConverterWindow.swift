// The installer window that turns an OnlineFix package's Windows DLLs into native
// macOS dylibs. The Converter button on the Steam store card and "Fetch fix
// automatically" both download the package, stage it, and open this window instead
// of silently applying a generic fix.
import AppKit
import Combine
import SwiftUI
import GlassUI

@MainActor
final class DLLConverterModel: ObservableObject {
    let session: DLLToDylib.Session

    @Published var selected: Set<String>
    @Published var installIntoGame: Bool
    @Published var patchPhoton: Bool
    @Published var routeAsSpacewar: Bool
    @Published var busy = false
    @Published var status = ""
    @Published var progress: [String] = []
    @Published var fraction: Double = 0
    @Published var didFail = false
    @Published var result: DLLToDylib.Result?
    @Published var error: String?
    @Published var windowsFallbackMessage: String?

    init(session: DLLToDylib.Session) {
        self.session = session
        self.selected = Set(session.supportedCandidates.map(\.id))
        self.installIntoGame = session.bundle != nil
        self.patchPhoton = session.config.photonIntegration || session.bundle != nil
        self.routeAsSpacewar = true
    }

    var bundle: URL? { session.bundle }
    var canInstallNatively: Bool { session.bundle != nil && !selected.isEmpty }
    var canPreview: Bool { !selected.isEmpty || !session.supportedCandidates.isEmpty }

    private func append(_ line: String, fraction: Double? = nil) {
        if let fraction { self.fraction = min(max(fraction, 0), 1) }
        status = line
        progress.append(line)
        if progress.count > 200 { progress.removeFirst(progress.count - 200) }
    }

    func convert() {
        guard !busy else { return }
        busy = true
        didFail = false
        error = nil
        windowsFallbackMessage = nil
        result = nil
        progress = []
        fraction = 0
        let session = self.session
        let selected = self.selected
        let options = DLLToDylib.Options(
            installIntoGame: installIntoGame,
            patchPhoton: patchPhoton,
            routeAsSpacewar: routeAsSpacewar)
        status = "Converting Windows DLLs into native macOS dylibs…"
        let filtered = DLLToDylib.Session(
            id: session.id, appID: session.appID, name: session.name,
            packageRoot: session.packageRoot, gameFolder: session.gameFolder,
            bundle: session.bundle, originalSteamAPI: session.originalSteamAPI,
            outputRoot: session.outputRoot,
            config: session.config,
            candidates: session.candidates.filter { !$0.supported || selected.contains($0.id) },
            packageName: session.packageName, createdAt: session.createdAt)
        Task { @MainActor in
            defer { self.busy = false }
            do {
                let converted = try await DLLToDylib.convertReporting(filtered, options: options) { line, fraction in
                    Task { @MainActor in self.append(line, fraction: fraction) }
                }
                self.result = converted
                self.fraction = 1
                self.append(converted.message, fraction: 1)
                if converted.installed {
                    OnlineFixEmbed.finishConversion(
                        appID: session.appID, name: session.name,
                        routeAsSpacewar: self.routeAsSpacewar, result: converted)
                }
            } catch {
                self.didFail = true
                self.error = error.localizedDescription
                self.status = "Conversion failed — stopped."
                self.append("✗ FAILED: \(error.localizedDescription)")
            }
        }
    }

    /// A Windows-only build cannot load Mach-O dylibs. This keeps the old working
    /// path available from the same installer for games with no native Mac build.
    func installWindowsFallback() {
        guard !busy, session.bundle == nil else { return }
        busy = true
        didFail = false
        error = nil
        progress = []
        fraction = 0
        status = "Installing OnlineFix for the Windows build (Wine/NotProton)…"
        let session = self.session
        let root = session.packageRoot
        Task { @MainActor in
            defer { self.busy = false }
            do {
                let outcome = try await Task.detached(priority: .userInitiated) {
                    try FixService.install(
                        appID: session.appID, name: session.name,
                        root: root, packageName: session.packageName,
                        progress: { line in
                            Task { @MainActor in
                                self.append(line, fraction: InstallProgressRelay.fraction(for: line))
                            }
                        })
                }.value
                if let outcomeError = outcome.error {
                    throw ManagerError(outcomeError)
                }
                guard outcome.installed else {
                    throw ManagerError(outcome.message.isEmpty
                        ? "The Windows OnlineFix install did not complete." : outcome.message)
                }
                var recorded = outcome
                let original = SomeAppPhotonPatches.apply(
                    appID: session.appID, name: session.name,
                    gameFolder: session.gameFolder, bundle: nil)
                if let note = original.note { recorded.notes.append(note) }
                OnlineFixEmbed.recordOutcome(
                    appID: session.appID, name: session.name,
                    outcome: recorded, routeAsSpacewar: !recorded.keepRealAppID)
                self.windowsFallbackMessage = recorded.message
                self.fraction = 1
                self.append("Windows OnlineFix installed for \(session.name).", fraction: 1)
            } catch {
                self.didFail = true
                self.error = error.localizedDescription
                self.status = "Install failed — stopped."
                self.append("✗ FAILED: \(error.localizedDescription)")
            }
        }
    }
}

struct DLLConverterView: View {
    @ObservedObject var model: DLLConverterModel

    private var session: DLLToDylib.Session { model.session }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if session.bundle == nil { windowsOnlyNote }
                    summary
                    candidates
                    options
                    statusArea
                    if let result = model.result { resultSummary(result) }
                }
                .padding(22)
            }
            Divider()
            footer
        }
        .frame(minWidth: 780, minHeight: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text("OnlineFix DLL → dylib Converter")
                    .font(.title2.weight(.semibold))
                Text(session.name + " · App " + String(session.appID))
                    .foregroundStyle(.secondary)
                Text(session.packageName.isEmpty ? session.packageRoot.lastPathComponent : session.packageName)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private var windowsOnlyNote: some View {
        GlassSection(title: "No native Mac build") {
            VStack(alignment: .leading, spacing: 8) {
                Text("The game folder has no native macOS .app bundle. A Windows .exe cannot load Mach-O dylibs; it runs under Wine/NotProton, which needs the original PE DLLs. You can still convert the package to inspect the generated dylibs, or install the working Windows OnlineFix.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(session.gameFolder.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private var summary: some View {
        GlassSection(title: "Package analysis") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 18) {
                    metric("DLLs", "\(session.candidates.count)")
                    metric("Convertible", "\(session.supportedCandidates.count)")
                    metric("Exports", "\(session.supportedCandidates.reduce(0) { $0 + $1.exports.count })")
                    metric("Skipped", "\(session.skippedCandidates.count)")
                }
                Divider()
                if session.config.values.isEmpty {
                    Text("No OnlineFix.ini values were found in the package; the converter uses the DLL export tables and the existing macSteam routing.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                        GridRow {
                            Text("RealAppId").foregroundStyle(.secondary)
                            Text(session.config.realAppID.isEmpty ? "—" : session.config.realAppID)
                            Text("FakeAppId").foregroundStyle(.secondary)
                            Text(session.config.fakeAppID.isEmpty ? "—" : session.config.fakeAppID)
                        }
                        GridRow {
                            Text("Photon").foregroundStyle(.secondary)
                            Text(session.config.photonIntegration ? "yes" : "no")
                            Text("Interfaces").foregroundStyle(.secondary)
                            Text(session.config.interfaces.isEmpty ? "—" : session.config.interfaces.joined(separator: ", "))
                        }
                    }
                    .font(.callout)
                }
                if let bundle = session.bundle {
                    Text("Native app: \(bundle.path)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private func metric(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var candidates: some View {
        GlassSection(title: "Windows DLLs → native dylibs") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(session.candidates.enumerated()), id: \.element.id) { index, candidate in
                    HStack(alignment: .top, spacing: 10) {
                        if candidate.supported {
                            Toggle("", isOn: Binding(
                                get: { model.selected.contains(candidate.id) },
                                set: { on in
                                    if on { model.selected.insert(candidate.id) }
                                    else { model.selected.remove(candidate.id) }
                                }))
                                .labelsHidden()
                                .toggleStyle(.checkbox)
                                .disabled(model.busy)
                        } else {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(.tertiary)
                                .frame(width: 14)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(candidate.relativePath)
                                    .font(.callout.weight(.medium))
                                Text(candidate.role.title)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                                if !candidate.architecture.isEmpty {
                                    Text(candidate.architecture)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if candidate.supported {
                                Text("\(candidate.exports.count) export(s) · \(candidate.strategy.title) → \(candidate.outputName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                ForEach(candidate.notes, id: \.self) { note in
                                    Text(note).font(.caption).foregroundStyle(.tertiary)
                                }
                            } else {
                                Text(candidate.skipReason ?? "Skipped")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            if let converted = model.result?.converted.first(where: { $0.relativePath == candidate.relativePath }) {
                                HStack(spacing: 10) {
                                    Label("\(converted.resolvedExports)/\(converted.expectedExports.count) exports resolved",
                                          systemImage: converted.missingExports.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .font(.caption)
                                        .foregroundStyle(converted.missingExports.isEmpty ? .green : .orange)
                                    if !converted.reexportedExports.isEmpty {
                                        Text("re-exports \(converted.reexportedExports.count) native symbols")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    if index < session.candidates.count - 1 { Divider().padding(.leading, 18) }
                }
            }
        }
    }

    private var options: some View {
        GlassSection(title: "Install") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Install converted dylibs into the native game bundle", isOn: $model.installIntoGame)
                    .disabled(model.busy || session.bundle == nil)
                Toggle("Apply OnlineFix Photon patches (original SomeAppOnlineFix patches first)", isOn: $model.patchPhoton)
                    .disabled(model.busy || session.bundle == nil)
                Toggle("Route the game as Spacewar (480) for OnlineFix matching", isOn: $model.routeAsSpacewar)
                    .disabled(model.busy)
                Text("The original executable and Steam API are backed up as *.onlinefix-backup. The converted dylibs are loaded on every launch through a tiny wrapper, and log to ~/Library/Application Support/macSteam/OnlineFixConverter/loaded.log. Every export is verified in-process before install; when the probe passes, the game is not launched for an automatic test. Normal OnlineFix Uninstall restores the originals and the original Photon patch backups.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private var statusArea: some View {
        GlassSection(title: "Progress") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(model.error ?? (model.status.isEmpty ? "Ready." : model.status))
                        .font(.callout)
                        .foregroundStyle(model.error == nil ? Color.primary : Color.red)
                        .textSelection(.enabled)
                    Spacer()
                    if model.busy || model.fraction > 0 {
                        Text("\(Int((min(max(model.fraction, 0), 1) * 100).rounded()))%")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(model.didFail ? .red : .secondary)
                    }
                }
                if model.busy || model.fraction > 0 {
                    ProgressView(value: min(max(model.fraction, 0), 1))
                        .progressViewStyle(.linear)
                        .tint(model.didFail ? .red : (model.result?.installed == true ? .green : .accentColor))
                }
                if !model.progress.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(model.progress.enumerated()), id: \.offset) { _, line in
                                Text(line).font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .frame(maxHeight: 110)
                }
                if let note = model.windowsFallbackMessage {
                    Text(note).font(.callout).foregroundStyle(.green).textSelection(.enabled)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private func resultSummary(_ result: DLLToDylib.Result) -> some View {
        GlassSection(title: "Conversion complete") {
            VStack(alignment: .leading, spacing: 8) {
                let expected = result.converted.reduce(0) { $0 + $1.expectedExports.count }
                let resolved = result.converted.reduce(0) { $0 + $1.resolvedExports }
                let coverage = expected == 0 ? 100.0 : Double(resolved) / Double(expected) * 100
                Label(String(format: "%.1f%% export coverage (%d/%d)", coverage, resolved, expected),
                      systemImage: resolved == expected ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(resolved == expected ? .green : .orange)
                Text(result.installed
                     ? "Installed into \(result.bundle?.lastPathComponent ?? "the game"). The export probe passed, so the game was not automatically launched or tested. Launch it from Steam when you want to play; the converted dylibs load automatically."
                     : "Preview built in \(result.outputRoot.path). Nothing was installed into the game.")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(Array(result.converted.enumerated()), id: \.offset) { _, item in
                    Text("\(item.sourceDLL) → \(item.outputName) · \(item.resolvedExports)/\(item.expectedExports.count) exports · \(item.strategy.title)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(result.notes, id: \.self) { note in
                    Text(note).font(.caption).foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if session.bundle == nil {
                Button("Install Windows OnlineFix (Wine)") { model.installWindowsFallback() }
                    .buttonStyle(.glass)
                    .disabled(model.busy)
            }
            Spacer()
            if let result = model.result, !result.installed, model.canInstallNatively {
                Text("Preview only").font(.caption).foregroundStyle(.secondary)
            }
            Button("Convert Only") { model.installIntoGame = false; model.convert() }
                .buttonStyle(.glass)
                .disabled(model.busy || model.selected.isEmpty)
            Button("Convert & Install") { model.installIntoGame = true; model.convert() }
                .buttonStyle(.glassProminent)
                .disabled(model.busy || !model.canInstallNatively)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }
}

@MainActor
final class DLLConverterWindowController: NSWindowController, NSWindowDelegate {
    static let shared = DLLConverterWindowController()
    private var model: DLLConverterModel?

    func show(session: DLLToDylib.Session) {
        let model = DLLConverterModel(session: session)
        let hosting = NSHostingController(rootView: DLLConverterView(model: model))
        let window = NSWindow(contentViewController: hosting)
        window.title = "OnlineFix DLL → dylib Converter"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 840, height: 720))
        window.center()
        self.model = model
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model = nil
    }
}
