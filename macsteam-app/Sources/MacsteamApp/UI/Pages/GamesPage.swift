// Games page: everything about the games on this Mac, in one place.
//
// Library games, OnlineFix games, and fixes share one page. Store owns game discovery
// and file imports, so the Games switch only selects existing game views.
import AppKit
import GlassUI
import OnlineFixApp
import SwiftUI

/// Which game view is showing.
enum GamesTab: String, CaseIterable, Identifiable {
    case library, onlineFix, fixes

    var id: Self { self }

    var title: String {
        switch self {
        case .library: "Library"
        case .onlineFix: "OnlineFix"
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
                subtitle: "Your library and OnlineFix games, together in one place."
            )
            Spacer(minLength: 24)
            Picker("Section", selection: $model.tab) {
                ForEach(GamesTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 340)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 24)
        .padding(.bottom, 18)
    }

    @ViewBuilder
    private var content: some View {
        switch model.tab {
        case .library:
            AppsPage(model: apps)
        case .onlineFix:
            OnlineFixEmbed.view(for: .myGames)
        case .fixes:
            FixesPage(model: fixes)
        }
    }
}
