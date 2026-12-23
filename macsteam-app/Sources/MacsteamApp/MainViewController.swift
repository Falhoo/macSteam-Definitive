// Main window content: the Liquid Glass shell (UI/GlassShell.swift) hosting macSteam's pages.
import AppKit
import SwiftUI
import NotProtonApp
import OnlineFixApp
import MacGameFixKit

final class MainViewController: NSHostingController<GlassShell> {
    let store: ConfigStore
    let model: ShellModel
    private var pages: PageControllers { model.pages }

    init(store: ConfigStore) {
        self.store = store
        let model = ShellModel(pages: PageControllers(store: store))
        self.model = model
        super.init(rootView: GlassShell(model: model))
        // Let the SwiftUI shell own the window's title and toolbar.
        sceneBridgingOptions = [.title, .toolbars]
        sizingOptions = []
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }

    override func viewWillAppear() {
        super.viewWillAppear()
        NSApp.appearance = AppAppearance.stored.nsAppearance
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.delegate = self
    }

    /// Show the Library for a game. The Steam store page hands a game over this way;
    /// the old Fixes sub-tab is gone, so the Store/Library is the landing page.
    func openFixes(appID: Int) {
        pages.gamesModel.show(.macSteamGames)
        model.select(.apps)
        pages.fixesModel.focus(appID: appID)
    }

    /// Show a game's settings in the merged OnlineFix Manager. The Apps pane's
    /// OnlineFix dialog hands the game over this way.
    func openOnlineFix(appID: Int) {
        pages.gamesModel.show(.macSteamGames)
        model.select(.apps)
        OnlineFixEmbed.openPatch(appID: appID)
    }

    // MARK: - Menu actions (routed via first responder / nil target)

    @objc func importZip() {
        model.select(.store)
        pages.storeModel.showImport()
    }
}

// MARK: - Window

extension MainViewController: NSWindowDelegate {
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        model.selection == .importApps || pages.storeModel.showingImport
            ? pages.importModel.reviewUndoManager : nil
    }
}

// MARK: - Pages

/// Every page's model, created once and reused. macSteam's own pages live in UI/Pages;
/// NotProton's and OnlineFix's pages come from their packages' Embed APIs.
@MainActor
final class PageControllers {
    private let store: ConfigStore

    // Built when a page first needs them, so launch does not start the Store page's
    // neighbours (art lookups, account checks) before the window is up.
    lazy var storeModel: StoreModel = StoreModel(store: store, onConfigChanged: { [weak self] in
        guard let self else { return }
        self.reloadConfig()
        self.storeModel.reloadFromStore()
    })
    lazy var fixesModel: FixesModel = FixesModel(store: store, onConfigChanged: { [weak self] in
        guard let self else { return }
        self.reloadConfig()
        self.fixesModel.refreshAfterInstall()
    })
    lazy var importModel: ImportModel = ImportModel(store: store, onConfigChanged: { [weak self] in
        self?.reloadConfig()
    })
    lazy var appsModel: AppsModel = AppsModel(store: store)
    lazy var steamLibraryModel: SteamLibraryModel = SteamLibraryModel()
    lazy var gamesModel: GamesModel = GamesModel(store: store, library: steamLibraryModel)
    lazy var installModel = InstallModel()
    lazy var repairModel = RepairModel()
    lazy var settingsModel: SettingsModel = SettingsModel(store: store, steamLibrary: steamLibraryModel)
    lazy var cloudSavesModel = CloudSavesModel()

    init(store: ConfigStore) {
        self.store = store
    }

    /// Pages that show config.yaml re-read it when another page changes it.
    private func reloadConfig() {
        appsModel.reloadFromStore()
        settingsModel.reload()
    }

    func content(for page: Page) -> PageContent {
        switch page {
        case .store: .native(AnyView(StorePage(model: storeModel, imports: importModel)))
        case .importApps: .native(AnyView(ImportPage(model: importModel)))
        // The older sidebar entries all land on the one Games page now, Fixes too.
        case .apps, .myGames, .fixes:
            .native(AnyView(GamesPage(model: gamesModel, apps: appsModel, library: gamesModel.library)))
        case .addGames: .native(AnyView(StorePage(model: storeModel, imports: importModel)))
        case .install: .native(AnyView(InstallPage(model: installModel)))
        case .repairSteam: .native(AnyView(RepairPage(model: repairModel)))
        case .settings: .native(AnyView(SettingsPage(model: settingsModel, steamLibrary: steamLibraryModel)))
        case .cloudSaves: .native(AnyView(CloudSavesPage(model: cloudSavesModel)))
        case .status: .native(NotProtonEmbed.view(for: .status))
        case .prefixes: .native(NotProtonEmbed.view(for: .prefixes))
        case .prefixBackups: .native(NotProtonEmbed.view(for: .backups))
        case .bridgeplay: .native(AnyView(BridgeplayView()))
        case .gameFixes: .native(Self.macGameFix(.games))
        case .improvements: .native(Self.macGameFix(.improvements))
        case .recomp: .native(Self.macGameFix(.recomp))
        case .gameFeel: .native(Self.macGameFix(.gameFeel))
        }
    }

    /// MacGameFix's pages say how tall they are from what they list, and a list of
    /// every fix is taller than the window: in the shell's split view that grew the
    /// whole page past the top of the window and left a blank pane. Given the
    /// window's own size, their lists scroll inside it as they do in their window.
    private static func macGameFix(_ screen: MacGameFixEmbed.Screen) -> AnyView {
        AnyView(
            VStack(spacing: 0) {
                // The page takes what is left of the window; its own list scrolls
                // inside that, as it does in MacGameFix's window.
                GeometryReader { size in
                    MacGameFixEmbed.pageView(for: screen)
                        .frame(width: size.size.width, height: size.size.height,
                               alignment: .topLeading)
                }
                MacGameFixEmbed.statusView()
            }
        )
    }

    /// Bookkeeping the old sidebar did when the selection moved.
    func willShow(_ page: Page, leaving previous: Page?) {
        if page == .apps || page == .myGames || page == .fixes {
            gamesModel.appearing()
        }
        if let previous, let left = Self.notProtonScreen(previous), previous != page {
            NotProtonEmbed.didLeave(left)
        }
        if page == .myGames {
            OnlineFixEmbed.refresh()
        }
    }

    private static func notProtonScreen(_ page: Page) -> NotProtonEmbed.Screen? {
        switch page {
        case .status: .status
        case .prefixes: .prefixes
        case .prefixBackups: .backups
        default: nil
        }
    }
}
