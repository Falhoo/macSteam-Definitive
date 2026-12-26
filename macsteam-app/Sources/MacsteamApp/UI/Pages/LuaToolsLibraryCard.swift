// Native LuaTools fixes card for a game's detail page in Games, matching the
// OnlineFix card there and the LuaTools fixes card on the Store page.
import AppKit
import GlassUI
import SwiftUI

@MainActor
struct LuaToolsLibraryCard: View {
    let appID: Int
    var onChanged: @MainActor () -> Void = {}

    @State private var fixes: [StoreLuaFix] = []
    @State private var stateText = "Loading LuaTools fixes…"
    @State private var stateTone: StatusTone = .neutral
    @State private var gameInstalled = false
    @State private var manifestInstalled = false
    @State private var busy = false
    @State private var message = ""
    @State private var messageTone: StatusTone = .neutral
    @State private var permissionPane: FileAccessGuidance.Pane?
    private let service = HubcapStoreFixes()

    var body: some View {
        GlassCard(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("LuaTools Fixes", systemImage: "bandage.fill")
                        .font(.headline)
                    if busy { ProgressView().controlSize(.small) }
                    Spacer(minLength: 8)
                    if !fixes.isEmpty {
                        StorePill(text: "\(fixes.count) available", symbol: "wrench.adjustable")
                    }
                }
                if !stateText.isEmpty {
                    Text(stateText)
                        .font(.callout)
                        .foregroundStyle(stateColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !message.isEmpty {
                    StoreStatusLine(text: message, tone: messageTone, isBusy: busy)
                }
                if let permissionPane {
                    Button("Open \(permissionPane.title)") {
                        NSWorkspace.shared.open(permissionPane.url)
                        self.permissionPane = nil
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
                if !fixes.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(fixes.enumerated()), id: \.element.id) { index, fix in
                            fixRow(fix)
                            if index < fixes.count - 1 {
                                Divider().opacity(0.4)
                            }
                        }
                    }
                }
                Text("LuaTools fixes are Windows DLL patches. When Steam has a native macOS build, "
                     + "they are not offered because the Mac build launches instead. "
                     + "Installing one requires the game to be installed in Steam.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .task(id: appID) { await refresh() }
    }

    private var stateColor: Color {
        switch stateTone {
        case .warn: .orange
        case .bad: .red
        case .ok: .green
        case .neutral: .secondary
        }
    }

    @ViewBuilder
    private func fixRow(_ fix: StoreLuaFix) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(fix.title)
                        .font(.callout.weight(.semibold))
                    if fix.includesOnlineFix {
                        StorePill(text: "OnlineFix", symbol: "bolt.fill", tint: .orange)
                    }
                    if fix.applied {
                        StorePill(text: fix.drifted ? "Changed" : "Applied",
                                  symbol: fix.drifted ? "exclamationmark.triangle.fill" : "checkmark",
                                  tint: fix.drifted ? .orange : .green)
                    }
                }
                if !fix.description.isEmpty {
                    Text(fix.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if fix.hasManifest {
                    Button(manifestInstalled ? "Manifest installed" : "Install manifest") {
                        perform("fix-manifest", fixID: fix.actionID)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(manifestInstalled || busy)
                }
                if fix.hasFix && (!fix.applied || fix.drifted) {
                    Button(fix.drifted ? "Reinstall fix" : "Install fix") {
                        perform("fix-install", fixID: fix.actionID)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
                    .disabled(!gameInstalled || busy)
                    .help(gameInstalled
                          ? "Download and install this LuaTools fix"
                          : "LuaTools fixes need the game's folder in Steam; install the game first")
                }
                if fix.applied {
                    Button("Uninstall", role: .destructive) {
                        perform("fix-undo", fixID: fix.actionID)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(busy)
                }
            }
            .fixedSize()
        }
        .padding(.vertical, 10)
    }

    private func refresh() async {
        guard !busy else { return }
        if fixes.isEmpty {
            stateText = "Loading LuaTools fixes…"
            stateTone = .neutral
        }
        let reply = await service.list(appID: appID)
        guard !Task.isCancelled else { return }
        render(reply)
    }

    private func render(_ reply: [String: Any]) {
        permissionPane = nil
        if let error = reply["error"] as? String {
            fixes = []
            stateTone = .bad
            stateText = error
            return
        }
        gameInstalled = reply["gameInstalled"] as? Bool ?? false
        manifestInstalled = reply["manifestInstalled"] as? Bool ?? false
        if reply["nativeMac"] as? Bool == true {
            fixes = []
            stateTone = .neutral
            stateText = "No LuaTools fixes: Steam has a native macOS build of this game, "
                + "so LuaTools' Windows fixes do not apply."
            return
        }
        let raw = reply["fixes"] as? [[String: Any]] ?? []
        if raw.isEmpty {
            fixes = []
            stateTone = .neutral
            stateText = "No LuaTools fixes for this game."
            return
        }
        stateTone = gameInstalled ? .neutral : .warn
        stateText = gameInstalled
            ? "\(raw.count) available"
            : "\(raw.count) available — install the game in Steam first"
        fixes = raw.enumerated().map { StoreLuaFix($0.element, index: $0.offset) }
    }

    private func perform(_ action: String, fixID: String) {
        guard !busy else { return }
        busy = true
        permissionPane = nil
        messageTone = .neutral
        message = "Working…"
        Task { @MainActor in
            let reply = await service.perform(action, appID: appID, fixID: fixID)
            busy = false
            if let error = reply["error"] as? String {
                messageTone = .bad
                message = error
                if let raw = reply["permission"] as? String {
                    permissionPane = FileAccessGuidance.Pane(rawValue: raw)
                }
                return
            }
            render(reply)
            messageTone = .ok
            message = reply["message"] as? String ?? ""
            onChanged()
        }
    }
}
