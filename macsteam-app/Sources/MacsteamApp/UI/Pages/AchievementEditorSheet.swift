// Achievement control for a game's page in the Games tab: a summary card and a
// sheet for editing any game's unlocks, with optional Steam profile upload for
// owned and Steam Family shared games.

import Combine
import GlassUI
import SwiftUI

struct AchievementLibraryCard: View {
    let appID: Int
    let name: String
    let owned: Bool

    @State private var summary: AchievementOverview?
    @State private var loading = true
    @State private var statusMessage = ""
    @State private var statusTone: StatusTone = .neutral
    @State private var showingEditor = false

    var body: some View {
        GlassCard(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    Label("Achievements", systemImage: "trophy.fill")
                        .font(.headline)
                    Spacer(minLength: 8)
                    if let summary {
                        StorePill(
                            text: "\(summary.unlocked) / \(summary.total) unlocked",
                            symbol: "trophy.fill",
                            tint: summary.unlocked == summary.total ? .green : nil)
                    } else if !owned {
                        StorePill(text: "Local only", symbol: "internaldrive", tint: .secondary)
                    }
                }

                Text(summaryText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button("Edit Achievements…", systemImage: "pencil.and.list.clipboard") {
                        showingEditor = true
                    }
                    .buttonStyle(.glassProminent)
                    .help("Choose which achievements this game shows as unlocked")
                    Spacer(minLength: 8)
                }

                if !statusMessage.isEmpty {
                    StoreStatusLine(text: statusMessage, tone: statusTone)
                }

                Text(owned
                     ? "Edit this game's achievements locally, or turn on Steam profile upload in the editor to update the achievements shown on your Steam profile."
                     : "Edit this game's achievements on this Mac. Steam profile uploads are only available for games owned by your Steam account.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
        .task(id: appID) { await refresh() }
        .sheet(isPresented: $showingEditor) {
            AchievementEditorSheet(appID: appID, name: name, owned: owned) { overview, note in
                summary = overview
                if let note, !note.isEmpty {
                    statusMessage = note
                    statusTone = .ok
                }
            }
        }
    }

    private var summaryText: String {
        if loading { return "Checking achievements…" }
        if let summary {
            return "\(summary.unlocked) of \(summary.total) achievement\(summary.total == 1 ? "" : "s") unlocked on this Mac."
        }
        return "No achievement list is cached yet. Open the editor to load it from Steam."
    }

    private func refresh() async {
        loading = true
        let result = await AchievementStore.overview(appID: appID, owned: owned)
        guard !Task.isCancelled else { return }
        summary = result
        loading = false
    }
}

@MainActor
final class AchievementEditorModel: ObservableObject {
    let appID: Int
    let name: String
    let owned: Bool

    @Published var definitions: [AchievementDefinition] = []
    @Published var selected: Set<String> = []
    @Published var uploadToProfile = false
    @Published var isLoading = true
    @Published var isSaving = false
    @Published var loadError: String?
    @Published var actionError: String?
    @Published var infoMessage: String?

    init(appID: Int, name: String, owned: Bool) {
        self.appID = appID
        self.name = name
        self.owned = owned
    }

    var canSave: Bool {
        !isLoading && !isSaving && !definitions.isEmpty
    }

    func load() async {
        isLoading = true
        loadError = nil
        actionError = nil
        infoMessage = nil
        do {
            let targetAppID = appID
            let defs = try await AchievementStore.definitions(appID: targetAppID, owned: owned)
            let unlocked = await Task.detached(priority: .userInitiated) {
                AchievementStore.loadUnlockedIDs(appID: targetAppID, definitions: defs)
            }.value
            guard !Task.isCancelled else { return }
            definitions = defs
            selected = unlocked
            uploadToProfile = false
        } catch {
            if !Task.isCancelled {
                loadError = error.localizedDescription
            }
        }
        isLoading = false
    }

    func toggle(_ id: String) {
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
        actionError = nil
    }

    func selectAll() {
        selected = Set(definitions.map(\.id))
        actionError = nil
    }

    func clearAll() {
        selected = []
        actionError = nil
    }

    struct SaveOutcome {
        let overview: AchievementOverview?
        let finished: Bool
        let message: String?
    }

    func save() async -> SaveOutcome {
        guard canSave else { return SaveOutcome(overview: nil, finished: false, message: nil) }
        isSaving = true
        actionError = nil
        infoMessage = nil
        defer { isSaving = false }

        let outcome: AchievementEditOutcome
        do {
            outcome = try await AchievementStore.applyEdit(
                appID: appID, owned: owned, definitions: definitions, selected: selected)
        } catch {
            actionError = error.localizedDescription
            return SaveOutcome(overview: nil, finished: false, message: nil)
        }

        guard owned, uploadToProfile else {
            return SaveOutcome(overview: outcome.overview, finished: true,
                               message: "Achievements updated on this Mac.")
        }

        infoMessage = "Uploading the selection to your Steam profile…"
        let orderedSelected = definitions.map(\.id).filter { selected.contains($0) }
        let upload = await SteamAchievementUploader.upload(
            appID: appID,
            selectedIDs: orderedSelected,
            allIDs: definitions.map(\.id))
        if upload.ok {
            return SaveOutcome(overview: outcome.overview, finished: true, message: upload.message)
        }
        actionError = "Saved locally, but the Steam profile upload failed: \(upload.message)"
        infoMessage = nil
        return SaveOutcome(overview: outcome.overview, finished: false, message: nil)
    }
}

private struct AchievementEditorSheet: View {
    let appID: Int
    let name: String
    let owned: Bool
    let onSaved: (AchievementOverview, String?) -> Void

    @StateObject private var model: AchievementEditorModel
    @State private var filter = ""
    @Environment(\.dismiss) private var dismiss

    init(appID: Int, name: String, owned: Bool,
         onSaved: @escaping (AchievementOverview, String?) -> Void) {
        self.appID = appID
        self.name = name
        self.owned = owned
        self.onSaved = onSaved
        _model = StateObject(wrappedValue: AchievementEditorModel(
            appID: appID, name: name, owned: owned))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Divider().opacity(0.5)

            if model.isLoading {
                loadingView
            } else if let error = model.loadError {
                loadFailureView(error)
            } else {
                editorView
                Divider().opacity(0.5)
                footer
            }
        }
        .padding(24)
        .frame(width: 740, height: 680)
        .background(.regularMaterial)
        .task(id: appID) { await model.load() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.accentColor.opacity(0.16))
                    .frame(width: 54, height: 54)
                Image(systemName: "trophy.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Achievements")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text(name)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(name)
            }
            Spacer(minLength: 12)
            StorePill(
                text: owned ? "Owned on Steam" : "Local only",
                symbol: owned ? "checkmark.seal.fill" : "internaldrive",
                tint: owned ? .green : .secondary)
        }
    }

    private var loadingView: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            ProgressView()
                .controlSize(.large)
            Text("Loading this game's achievements…")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Steam may need a moment to fetch a list the first time this game is opened.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            Button("Cancel") { dismiss() }
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)
                .padding(.top, 2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadFailureView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 30))
                .foregroundStyle(.orange)
            Text("Couldn't load achievements")
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 500)
            HStack(spacing: 10) {
                Button("Try Again") { Task { await model.load() } }
                    .buttonStyle(.glass)
                Button("Close") { dismiss() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.cancelAction)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filteredDefinitions: [AchievementDefinition] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.definitions }
        return model.definitions.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.detail.localizedCaseInsensitiveContains(query)
                || $0.id.localizedCaseInsensitiveContains(query)
        }
    }

    private var editorView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(model.selected.count) of \(model.definitions.count) selected")
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                    Text("Tick the achievements this game should show as unlocked.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Select All") { model.selectAll() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.isSaving)
                Button("Clear") { model.clearAll() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .disabled(model.isSaving)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter achievements", text: $filter)
                    .textFieldStyle(.plain)
                if !filter.isEmpty {
                    Button {
                        filter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear filter")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.primary.opacity(0.12), lineWidth: 0.75)
            }

            if filteredDefinitions.isEmpty {
                VStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Text("No achievements match “\(filter)”.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(filteredDefinitions) { achievement in
                            achievementRow(achievement)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.automatic)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func achievementRow(_ achievement: AchievementDefinition) -> some View {
        let isSelected = model.selected.contains(achievement.id)
        return Button {
            guard !model.isSaving else { return }
            model.toggle(achievement.id)
        } label: {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(.top, 1)

                achievementIcon(achievement)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(achievement.name)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if achievement.hidden {
                            StorePill(text: "Hidden", symbol: "eye.slash")
                        }
                        Spacer(minLength: 6)
                        if isSelected {
                            Text("Unlocked")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                    if !achievement.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(achievement.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035)))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07),
                                  lineWidth: 0.75)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isSaving)
        .accessibilityLabel("\(achievement.name), \(isSelected ? "unlocked" : "locked")")
        .help(achievement.detail.isEmpty ? achievement.name : achievement.detail)
    }

    @ViewBuilder
    private func achievementIcon(_ achievement: AchievementDefinition) -> some View {
        let placeholder = ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.accentColor.opacity(0.12))
            Image(systemName: "trophy.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor.opacity(0.85))
        }
        if let url = iconURL(achievement) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                default: placeholder
                }
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            placeholder.frame(width: 34, height: 34)
        }
    }

    private func iconURL(_ achievement: AchievementDefinition) -> URL? {
        guard let icon = achievement.icon, !icon.isEmpty else { return nil }
        if icon.hasPrefix("http://") || icon.hasPrefix("https://") {
            return URL(string: icon)
        }
        return URL(string: "https://shared.steamstatic.com/community_assets/images/apps/\(appID)/\(icon)")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if owned {
                Toggle(isOn: $model.uploadToProfile) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Upload to Steam profile (owned games only)")
                            .font(.callout.weight(.semibold))
                        Text("Stores this selection on your Steam account. Unselected achievements are also locked on your profile. Works for owned and Steam Family shared games.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .disabled(model.isSaving)
                .help("Upload this selection to your Steam profile")
            } else {
                Label("This game isn't owned on your Steam account, so changes stay local to this Mac.",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let error = model.actionError {
                StoreStatusLine(text: error, tone: .bad, isBusy: model.isSaving)
            } else if let info = model.infoMessage {
                StoreStatusLine(text: info, tone: .neutral, isBusy: model.isSaving)
            } else if model.isSaving {
                StoreStatusLine(
                    text: model.owned && model.uploadToProfile
                        ? "Saving locally and uploading to Steam…"
                        : "Saving achievements…",
                    tone: .neutral,
                    isBusy: true)
            }

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button(model.actionError == nil ? "Cancel" : "Close") {
                    dismiss()
                }
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)
                .disabled(model.isSaving)

                Button {
                    save()
                } label: {
                    Label(saveButtonTitle, systemImage: model.owned && model.uploadToProfile
                          ? "arrow.up.circle.fill" : "checkmark.circle.fill")
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canSave || model.isSaving)
            }
        }
    }

    private var saveButtonTitle: String {
        if model.isSaving {
            return model.owned && model.uploadToProfile ? "Uploading…" : "Saving…"
        }
        return model.owned && model.uploadToProfile ? "Save & Upload" : "Save Changes"
    }

    private func save() {
        Task {
            let result = await model.save()
            if let overview = result.overview {
                onSaved(overview, result.finished ? result.message : nil)
            }
            if result.finished {
                dismiss()
            }
        }
    }
}
