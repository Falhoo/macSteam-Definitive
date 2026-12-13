// Store › MacGameFix: the fix or the recomp MacGameFix carries for a game, on the
// game's own row, so the Store can install it where the game was found.
//
// The work is MacGameFix's own (macgamefix/Sources, hosted through
// MacGameFixEmbed); this only holds what each row is told to show.
import Combine
import MacGameFixKit
import SwiftUI

@MainActor
final class StoreMacGameFixModel: ObservableObject {
    /// The Store's one list of rows, shared by both tabs' rows.
    static let shared = StoreMacGameFixModel()

    struct Row {
        var folder: URL?
        var fix: MacGameFixEmbed.StoreFix?
        var recomp: MacGameFixEmbed.StoreRecomp?
        /// What the row is doing: "Installing fix…", "Building…"
        var busy: String?
        /// What it last said, for the row's help.
        var message: String?
        /// False until the folder, the fix and the recomp have been looked for.
        var looked = false
    }

    @Published private(set) var rows: [Int: Row] = [:]

    private var looking: Set<Int> = []

    /// Looks once per game: its folder, its fix and its recomp.
    func look(appID: Int) async {
        guard rows[appID]?.looked != true, !looking.contains(appID) else { return }
        looking.insert(appID)
        defer { looking.remove(appID) }

        let folder = await Task.detached { SteamLibrary.installDir(appID: appID) }.value
        var row = Row(folder: folder)
        if let folder {
            row.fix = await MacGameFixEmbed.storeFix(folder: folder)
        }
        row.recomp = await MacGameFixEmbed.storeRecomp(appID: appID, folder: folder)
        row.looked = true
        rows[appID] = row
    }

    /// Installs the fix, or takes it out when it is in.
    func toggleFix(appID: Int) {
        guard var row = rows[appID], let fix = row.fix, let folder = row.folder,
              row.busy == nil else { return }
        let removing = fix.installed
        row.busy = removing ? "Removing fix…" : "Installing fix…"
        row.message = nil
        rows[appID] = row
        Task { @MainActor in
            let said = removing
                ? await MacGameFixEmbed.removeFix(folder: folder)
                : await MacGameFixEmbed.installFix(folder: folder)
            var row = self.rows[appID] ?? Row()
            row.busy = nil
            row.message = said
            row.fix = await MacGameFixEmbed.storeFix(folder: folder)
            self.rows[appID] = row
        }
    }

    /// Opens the recomp's installer, which builds the game from the copy owned here.
    func installRecomp(appID: Int) {
        guard var row = rows[appID], let recomp = row.recomp, row.busy == nil else { return }
        row.busy = "Getting its installer…"
        row.message = nil
        rows[appID] = row
        Task { @MainActor in
            let said = await MacGameFixEmbed.installRecomp(appID: appID, folder: row.folder)
            var row = self.rows[appID] ?? Row()
            row.busy = nil
            row.message = said
            if let folder = row.folder {
                row.recomp = await MacGameFixEmbed.storeRecomp(appID: appID, folder: folder)
            }
            _ = recomp
            self.rows[appID] = row
        }
    }
}

/// The row's MacGameFix controls: a fix, a recomp, or nothing when it carries neither.
struct StoreMacGameFixControls: View {
    var appID: Int
    @ObservedObject private var model = StoreMacGameFixModel.shared

    var body: some View {
        HStack(spacing: 6) {
            if let row = model.rows[appID], let busy = row.busy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
            } else {
                if let fix = model.rows[appID]?.fix { fixButton(fix) }
                if let recomp = model.rows[appID]?.recomp { recompButton(recomp) }
            }
        }
        .task(id: appID) { await model.look(appID: appID) }
    }

    @ViewBuilder
    private func fixButton(_ fix: MacGameFixEmbed.StoreFix) -> some View {
        Button {
            model.toggleFix(appID: appID)
        } label: {
            Label(fix.installed ? "Fixed" : "Fix",
                  systemImage: fix.installed ? "checkmark.seal.fill" : "wrench.and.screwdriver")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.glass)
        .foregroundStyle(fix.installed ? AnyShapeStyle(.green) : AnyShapeStyle(.primary))
        .disabled(fix.cannotInstall != nil && !fix.installed)
        .help(fixHelp(fix))
        .accessibilityLabel(fix.installed ? "Remove the MacGameFix fix for this game"
                                          : "Install the MacGameFix fix for this game")
    }

    private func fixHelp(_ fix: MacGameFixEmbed.StoreFix) -> String {
        var lines = ["MacGameFix: \(fix.title)", "", fix.symptom]
        if let why = fix.why.isEmpty ? nil : fix.why { lines += ["", why] }
        lines += ["", "Now: \(fix.state)"]
        if let cannot = fix.cannotInstall { lines += ["", cannot] }
        if let message = model.rows[appID]?.message { lines += ["", message] }
        lines += ["", fix.installed ? "Click to take the fix out." : "Click to install it."]
        return lines.joined(separator: "\n")
    }

    @ViewBuilder
    private func recompButton(_ recomp: MacGameFixEmbed.StoreRecomp) -> some View {
        Button {
            model.installRecomp(appID: appID)
        } label: {
            Label(recomp.installed ? "Recomp ✓" : "Recomp", systemImage: "cpu")
        }
        .buttonStyle(.glass)
        .foregroundStyle(recomp.installed ? AnyShapeStyle(.green) : AnyShapeStyle(.primary))
        .help(recompHelp(recomp))
        .accessibilityLabel(recomp.installed ? "Open the recomp's installer again"
                                             : "Build this game for Apple silicon (recomp)")
    }

    private func recompHelp(_ recomp: MacGameFixEmbed.StoreRecomp) -> String {
        var lines = ["MacGameFix: \(recomp.title)", "", recomp.summary]
        if let version = recomp.version { lines += ["", "Installer: \(version)"] }
        if let message = model.rows[appID]?.message { lines += ["", message] }
        return lines.joined(separator: "\n")
    }
}
