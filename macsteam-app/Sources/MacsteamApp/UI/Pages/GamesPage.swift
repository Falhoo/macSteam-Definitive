// Games page: everything about the games on this Mac, in one place.
//
// The sidebar used to have four entries for this — Apps (what macSteam unlocks),
// My Games and Add Games (OnlineFix's two halves) and Import Apps (files) — and
// picking between them meant knowing which of them a game was "in" before you
// could see it. They are one page now: the list, the OnlineFix list, and adding,
// behind a segmented switch at the top. Each half is still its own view, so
// nothing about them changed except where they are reached from.
import AppKit
import GlassUI
import OnlineFixApp
import SwiftUI

/// Which half of the page is showing. The sidebar's old entries map onto these, so
/// a link that used to open "Add Games" still lands on adding.
enum GamesTab: String, CaseIterable, Identifiable {
    case library, onlineFix, add, fixes

    var id: Self { self }

    var title: String {
        switch self {
        case .library: "Library"
        case .onlineFix: "OnlineFix"
        case .add: "Add"
        case .fixes: "Fixes"
        }
    }
}

@MainActor
final class GamesModel: ObservableObject {
    let store: ConfigStore
    @Published var tab: GamesTab = .library
    /// The half a caller asked for, used once by the page as it opens. A menu action
    /// or a store card picks it; pressing "Games" in the sidebar clears it, so the
    /// plain entry is the library again rather than whatever was last opened.
    private var asked: GamesTab?

    init(store: ConfigStore) {
        self.store = store
    }

    /// Show a half of the page, from a menu action or a hand-off.
    func show(_ tab: GamesTab) {
        asked = tab
        self.tab = tab
    }

    /// Called as the page appears: honour the ask, or go back to the library.
    func appearing() {
        tab = asked ?? .library
        asked = nil
    }
}

struct GamesPage: View {
    @ObservedObject var model: GamesModel
    @ObservedObject var apps: AppsModel
    @ObservedObject var imports: ImportModel
    @ObservedObject var fixes: FixesModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.35)
            content
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            PageHeader(
                title: "Games",
                subtitle: "Everything macSteam does with a game: the ones it unlocks, the ones "
                    + "OnlineFix patches, and adding more from Steam or from a file."
            )
            Spacer(minLength: 24)
            Picker("Section", selection: $model.tab) {
                ForEach([GamesTab.library, .onlineFix, .add]) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 340)
            .padding(.trailing, 32)
        }
        .padding(.top, 24)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var content: some View {
        switch model.tab {
        case .library:
            AppsPage(model: apps)
        case .onlineFix:
            OnlineFixEmbed.view(for: .myGames)
        case .add:
            AddGamesPane(imports: imports) { model.tab = .library }
        case .fixes:
            FixesPage(model: fixes)
        }
    }
}

/// Adding a game: from Steam (OnlineFix's own list) or from a file. The file half is
/// the Import page unchanged, in a sheet, because it is a three-step flow of its own
/// and squeezed inline it had nowhere to put the review list.
private struct AddGamesPane: View {
    @ObservedObject var imports: ImportModel
    let onDone: () -> Void

    @State private var importing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Add from Steam below, or bring a game in from a file.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 16)
                Button {
                    importing = true
                } label: {
                    Label("Import a file…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.glass)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 12)
            OnlineFixEmbed.view(for: .addGames)
        }
        .sheet(isPresented: $importing) {
            VStack(spacing: 0) {
                HStack {
                    Text("Import a file")
                        .font(.title3.weight(.semibold))
                    Spacer()
                    Button("Done") { importing = false }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(16)
                Divider()
                ImportPage(model: imports)
            }
            .frame(width: 760, height: 580)
        }
    }
}
