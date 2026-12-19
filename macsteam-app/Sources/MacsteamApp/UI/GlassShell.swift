// The Liquid Glass window shell: frosted background, sidebar, light/dark toggle and
// animated page changes. Each page is still macSteam's own view controller, hosted
// inside the shell (see PageControllers in MainViewController.swift).

import AppKit
import GlassUI
import SwiftUI

// MARK: - Pages

enum Page: String, CaseIterable, Identifiable, Hashable {
    case store, fixes, importApps, apps
    case myGames, addGames
    case install, repairSteam, settings, cloudSaves
    case status, prefixes, prefixBackups, bridgeplay
    case gameFixes, improvements, recomp, gameFeel

    var id: Self { self }

    var title: String {
        switch self {
        case .store: "Store"
        case .fixes: "Fixes"
        case .importApps: "Import a file"
        case .apps: "Games"
        case .myGames: "My Games"
        case .addGames: "Add Games"
        case .install: "Install"
        case .repairSteam: "Repair Steam"
        case .settings: "Settings"
        case .cloudSaves: "Cloud Saves"
        case .status: "Status"
        case .prefixes: "Prefixes"
        case .prefixBackups: "Prefix Backups"
        case .bridgeplay: "Bridge Play"
        case .gameFixes: "Game Fixes"
        case .improvements: "Improvements"
        case .recomp: "Recomp"
        case .gameFeel: "Game Feel"
        }
    }

    var tint: Color {
        switch self {
        case .store: .blue
        case .fixes: .red
        case .importApps: .green
        case .apps: .indigo
        case .myGames: .orange
        case .addGames: .yellow
        case .install: .blue
        case .repairSteam: .gray
        case .settings: .gray
        case .cloudSaves: .cyan
        case .status: .green
        case .prefixes: .purple
        case .prefixBackups: .pink
        case .bridgeplay: .blue
        case .gameFixes: .teal
        case .improvements: .mint
        case .recomp: .brown
        case .gameFeel: .green
        }
    }

    var symbol: String {
        switch self {
        case .store: "cart"
        case .fixes: "cross.case"
        case .importApps: "square.and.arrow.down"
        case .apps: "square.grid.2x2"
        case .myGames: "gamecontroller"
        case .addGames: "plus.square.on.square"
        case .install: "shield.lefthalf.filled"
        case .repairSteam: "wrench.and.screwdriver"
        case .settings: "gearshape"
        case .cloudSaves: "icloud"
        case .status: "checklist"
        case .prefixes: "externaldrive"
        case .prefixBackups: "externaldrive.badge.timemachine"
        case .bridgeplay: "play.desktopcomputer"
        case .gameFixes: "wrench.and.screwdriver"
        case .improvements: "sparkles"
        case .recomp: "cpu"
        case .gameFeel: "gamecontroller.badge.filled.fill"
        }
    }
}

enum SidebarSection: String, CaseIterable, Identifiable {
    case library = "Library"
    case onlineFix = "OnlineFix"
    case macSteam = "macSteam"
    case notProton = "NotProton"
    case macGameFix = "MacGameFix"

    var id: Self { self }

    var pages: [Page] {
        switch self {
        // The Games page contains the library and OnlineFix list. Store owns game
        // discovery and file imports; Fixes opens for a selected game.
        case .library: [.store, .apps]
        case .onlineFix: []
        case .macSteam: [.install, .repairSteam, .settings, .cloudSaves]
        case .notProton: [.status, .prefixes, .prefixBackups, .bridgeplay]
        case .macGameFix: [.gameFixes, .improvements, .recomp, .gameFeel]
        }
    }
}

// MARK: - Appearance

enum AppAppearance: String, CaseIterable, Identifiable {
    case light, dark

    static let storageKey = "glassUIAppearance"

    /// The choice saved by the sidebar toggle (dark until the user picks).
    static var stored: AppAppearance {
        AppAppearance(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .dark
    }

    var id: Self { self }
    var title: String { rawValue.capitalized }
    var symbol: String { self == .light ? "sun.max.fill" : "moon.fill" }
    var colorScheme: ColorScheme { self == .light ? .light : .dark }
    var nsAppearance: NSAppearance? { NSAppearance(named: self == .dark ? .darkAqua : .aqua) }
}

// MARK: - Installed?

/// Whether the dylibs are in Steam. Until they are, the Library, OnlineFix, NotProton
/// and MacGameFix tabs have nothing to work on — an empty Store and a game list of
/// nothing — so they stay out of the sidebar and the app opens on Install.
@MainActor
final class InstallGate: ObservableObject {
    static let shared = InstallGate()

    @Published private(set) var installed = InstallGate.read()

    /// A deployed dylib is what every other page needs. `.outdated` is still a dylib
    /// at work (Install says there is a newer one); `.needsOnlineFix` is not, since
    /// this build ships OnlineFix as its own dylib and Steam is not loading it yet.
    private static func read() -> Bool {
        switch SteamInstaller.status() {
        case .installed, .outdated: return true
        case .needsOnlineFix, .notInstalled, .foreign, .steamMissing: return false
        }
    }

    func refresh() {
        let now = InstallGate.read()
        if now != installed { installed = now }
    }
}

// MARK: - Shell

@MainActor
final class ShellModel: ObservableObject {
    @Published private(set) var selection: Page = .store
    let pages: PageControllers

    init(pages: PageControllers) {
        self.pages = pages
        // Nothing installed yet: Install is the only page with something to do.
        if !InstallGate.shared.installed { selection = .install }
        pages.willShow(selection, leaving: nil)
    }

    /// Called when the dylibs go in or come out: leaves a page the sidebar no longer
    /// shows rather than standing on it.
    func installStateChanged() {
        guard !InstallGate.shared.installed else { return }
        guard !SidebarSection.macSteam.pages.contains(selection) else { return }
        select(.install)
    }

    func select(_ page: Page) {
        guard page != selection else { return }
        pages.willShow(page, leaving: selection)
        selection = page
    }
}

struct GlassShell: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: ShellModel
    @StateObject private var gate = InstallGate.shared
    @AppStorage(AppAppearance.storageKey) private var appearance: AppAppearance = .dark

    var body: some View {
        // Visibility is pinned to .all so the sidebar can never be collapsed.
        NavigationSplitView(columnVisibility: .constant(.all)) {
            Sidebar(selection: selection, installed: gate.installed)
                // Inside an AppKit window the split view ignores the ideal width, so pin it.
                .frame(minWidth: 220, idealWidth: 236, maxWidth: 290)
                .navigationSplitViewColumnWidth(min: 220, ideal: 236, max: 290)
                .toolbar(removing: .sidebarToggle)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    AppearanceToggle(appearance: $appearance)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                        .padding(.top, 4)
                }
        } detail: {
            let page = model.selection
            ZStack {
                pageView(page)
                    .id(page)
                    .transition(PageTransition())
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.34), value: page)
            .navigationTitle(page.title)
            .background { FrostedBackground() }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            // The corner of the window: whether a newer macSteam is out, and how far
            // it has got. Sparkle does the work, this is where you can see it.
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    UpdateBadge()
                        .padding(.trailing, 2)
                }
            }
        }
        .preferredColorScheme(appearance.colorScheme)
        // Installing is done by Steam's own files changing under us, so look again
        // when the player comes back to the app rather than on a timer.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            gate.refresh()
        }
        .onChange(of: gate.installed) { _, _ in model.installStateChanged() }
    }

    @ViewBuilder
    private func pageView(_ page: Page) -> some View {
        switch model.pages.content(for: page) {
        case .native(let view): view
        case .hosted(let controller): HostedPage(controller: controller)
        }
    }

    private var selection: Binding<Page?> {
        Binding(
            get: { model.selection },
            set: { if let page = $0 { model.select(page) } }
        )
    }
}

// MARK: - Hosting macSteam's view controllers

/// Shows one of macSteam's existing view controllers inside the SwiftUI shell.
struct HostedPage: NSViewControllerRepresentable {
    let controller: NSViewController

    func makeNSViewController(context: Context) -> PageContainer {
        PageContainer(hosting: controller)
    }

    func updateNSViewController(_ container: PageContainer, context: Context) {}

    static func dismantleNSViewController(_ container: PageContainer, coordinator: ()) {
        container.release()
    }
}

/// A fresh container per appearance, so the long-lived page controller can move from the
/// outgoing container to the incoming one even while a transition is running.
final class PageContainer: NSViewController {
    private let page: NSViewController

    init(hosting page: NSViewController) {
        self.page = page
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        attach()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        attach()
    }

    private func attach() {
        guard page.parent !== self else { return }
        page.view.removeFromSuperview()
        page.removeFromParent()
        addChild(page)
        let pageView = page.view
        pageView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pageView)
        NSLayoutConstraint.activate([
            pageView.topAnchor.constraint(equalTo: view.topAnchor),
            pageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    /// Gives the page back, unless a newer container has already taken it.
    func release() {
        guard page.parent === self else { return }
        page.view.removeFromSuperview()
        page.removeFromParent()
    }
}

// MARK: - Light / dark toggle

/// Light / dark switch pinned to the bottom of the sidebar.
struct AppearanceToggle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var appearance: AppAppearance

    private let options = AppAppearance.allCases
    private var selectedIndex: Int { options.firstIndex(of: appearance) ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                let isSelected = appearance == option
                Button {
                    select(option)
                } label: {
                    Label(option.title, systemImage: option.symbol)
                        .font(.callout.weight(.medium))
                        .symbolEffect(.bounce, value: isSelected && !reduceMotion)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        // Sliding selection pill.
        .background(alignment: .leading) {
            GeometryReader { proxy in
                let segment = proxy.size.width / CGFloat(options.count)
                Capsule()
                    .fill(.primary.opacity(0.12))
                    .frame(width: segment)
                    .offset(x: segment * CGFloat(selectedIndex))
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.25), value: appearance)
        .padding(4)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func select(_ option: AppAppearance) {
        guard option != appearance else { return }
        if !reduceMotion { AppearanceTransition.crossfade(to: option) }
        appearance = option
    }
}

/// Cross-fades the whole window (title bar included) between light and dark.
@MainActor
enum AppearanceTransition {
    static func crossfade(to option: AppAppearance, duration: CFTimeInterval = 0.45) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        // The theme frame is the content view's superview; fading it covers the toolbar too.
        if let layer = (window.contentView?.superview ?? window.contentView)?.layer {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "appearanceCrossfade")
        }
        // Switch now, in the same transaction as the fade. Set app-wide so every window
        // (Properties, Cloud Redirect) follows, not just the main one.
        NSApp.appearance = option.nsAppearance
    }
}
