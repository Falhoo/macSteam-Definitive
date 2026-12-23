// Apps page: the games macSteam unlocks (config.yaml `apps`), as glass cards with their
// DLC nested under them. Logic ported from the Apps section of ConfigViewController and
// from AppCardListView: selection, Delete / File > Remove (⌘⌫), context menus,
// double-click for Properties, the OnlineFix hand-off and the art size slider.
import AppKit
import Combine
import OnlineFixApp
import GlassUI
import SwiftUI

@MainActor
final class AppsModel: ObservableObject {
    /// A listed game, with the DLC that nest under it. A DLC whose parent is not listed
    /// is a game of its own here, so it stays visible and removable.
    struct Game: Identifiable, Equatable {
        let appID: Int
        var dlc: [Int]
        var id: Int { appID }
    }

    // Row size. Same units, defaults key and notification as AppCardListView, so the
    // Import page's "use this size in Apps" keeps working.
    static let rowHeightDefaultsKey = "AppsRowHeight"
    static let rowHeightChanged = Notification.Name("AppsRowHeightChanged")
    static let minRowHeight: CGFloat = 48
    static let maxRowHeight: CGFloat = 160
    static let rowHeightStep: CGFloat = 14   // 9 stops, 48...160
    // 90 lands on the 4th of 9 stops, the "return to default" (Option-click the slider).
    static let defaultRowHeight: CGFloat = 90
    static let artInset: CGFloat = 8
    static let artAspect: CGFloat = 460.0 / 215.0
    private static let snapDistance: CGFloat = 3
    // Decode at 2x the largest art so resizing up never blurs.
    private static var decodeWidth: CGFloat {
        ((maxRowHeight - 2 * artInset) * artAspect * 2).rounded()
    }

    let store: ConfigStore

    @Published private(set) var games: [Game] = []
    @Published private(set) var searchQuery = ""
    @Published private(set) var expanded: Set<Int> = []
    @Published private(set) var selection: Set<Int> = []
    @Published private(set) var rowHeight: CGFloat
    @Published private(set) var resolvedNames: [Int: String] = [:]

    /// Receives File > Remove (⌘⌫, `removeApps:` with a nil target) while the page is
    /// on screen; see AppsResponderBridge.
    let commandResponder = AppsCommandResponder()

    private var selectionAnchor: Int?
    private let art = StoreArtLoader()
    private var propertiesWindows: [Int: AppsPropertiesWindowController] = [:]
    private var subscriptions: Set<AnyCancellable> = []

    private var appIDs: [Int] { store.config.apps }

    init(store: ConfigStore) {
        self.store = store
        self.rowHeight = Self.loadRowHeight()

        commandResponder.onRemove = { [weak self] in self?.removeSelection() }
        commandResponder.canRemove = { [weak self] in !(self?.selection.isEmpty ?? true) }
        commandResponder.onSelectAll = { [weak self] in self?.selectAll() }

        // Import already wrote the new size to defaults, so adopt it (no persist).
        NotificationCenter.default.publisher(for: Self.rowHeightChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.externalRowHeightChanged() }
            .store(in: &subscriptions)

        reloadFromStore()
    }

    /// Rebuilds the list from config.yaml; also called when another page changes it.
    func reloadFromStore() {
        rebuildTree()
        resolveAll()
    }

    // MARK: Tree

    // A DLC nests only when its parent is also listed; an orphan stays top-level and
    // removable. List order preserved so the main app stays first.
    private func rebuildTree() {
        var index: [Int: Int] = [:]
        var order: [Game] = []
        for id in appIDs where !isNestableDLC(id) {
            index[id] = order.count
            order.append(Game(appID: id, dlc: []))
        }
        for id in appIDs where isNestableDLC(id) {
            if let parent = store.config.appParents[id], let i = index[parent] {
                order[i].dlc.append(id)
            } else {
                index[id] = order.count
                order.append(Game(appID: id, dlc: []))
            }
        }
        if order != games { games = order }

        let gameIDs = Set(order.map(\.appID))
        let keptExpanded = expanded.intersection(gameIDs)
        if keptExpanded != expanded { expanded = keptExpanded }
        let visible = Set(visibleIDs)
        let keptSelection = selection.intersection(visible)
        if keptSelection != selection { selection = keptSelection }
        if let anchor = selectionAnchor, !visible.contains(anchor) { selectionAnchor = nil }
    }

    private func isNestableDLC(_ id: Int) -> Bool {
        guard let parent = store.config.appParents[id] else { return false }
        return appIDs.contains(parent)
    }

    private func game(_ appID: Int) -> Game? { games.first { $0.appID == appID } }

    /// Rows on screen, top to bottom: each game, then its DLC when it is expanded.
    private var visibleIDs: [Int] {
        filteredGames.flatMap { game in
            [game.appID] + (expanded.contains(game.appID) ? game.dlc : [])
        }
    }

    var filteredGames: [Game] { filteredGames(matching: searchQuery) }

    func filteredGames(matching query: String) -> [Game] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return games }
        return games.filter { game in
            ([game.appID] + game.dlc).contains { appID in
                String(appID).contains(query)
                    || displayName(for: appID).localizedCaseInsensitiveContains(query)
            }
        }
    }

    func updateSearch(_ query: String) {
        if searchQuery != query { searchQuery = query }
        let visible = Set(visibleIDs)
        let keptSelection = selection.intersection(visible)
        if keptSelection != selection { selection = keptSelection }
        if let anchor = selectionAnchor, !visible.contains(anchor) { selectionAnchor = nil }
    }

    // MARK: Names & art

    private func resolveAll() {
        // Only names are fetched here. Header art is loaded lazily per visible
        // card by StoreArtImage through the shared disk/memory/decode caches,
        // instead of starting one network task for every configured app.
        art.resolveNames(appIDs) { [weak self] names in
            guard let self else { return }
            var merged = self.resolvedNames
            for (id, name) in names {
                merged[id] = name
            }
            if merged != self.resolvedNames {
                self.resolvedNames = merged
            }
        }
    }

    // Store name, then persisted lua name, then bare id, so unresolved ids still read.
    func displayName(for appID: Int) -> String {
        if let n = resolvedNames[appID], !n.isEmpty { return n }
        if let n = art.name(for: appID) { return n }
        if let n = store.config.appNames[appID], !n.isEmpty { return n }
        return "App \(appID)"
    }

    func artURL(for appID: Int) -> String {
        SteamLibraryGame.headerURL(for: appID)
    }

    // DLC count nested under a base game, for the removal confirmation copy.
    func dlcCount(for appID: Int) -> Int { game(appID)?.dlc.count ?? 0 }

    // MARK: Disclosure

    func isExpanded(_ appID: Int) -> Bool { expanded.contains(appID) }

    func setExpanded(_ appID: Int, _ open: Bool) {
        if open {
            expanded.insert(appID)
        } else {
            expanded.remove(appID)
            // Hidden DLC rows leave the selection, as they did in the outline view.
            let hidden = Set(game(appID)?.dlc ?? [])
            selection.subtract(hidden)
            if let anchor = selectionAnchor, hidden.contains(anchor) { selectionAnchor = appID }
        }
    }

    // MARK: Selection

    func isSelected(_ appID: Int) -> Bool { selection.contains(appID) }

    /// A click on a row: plain click selects it, ⌘ toggles it, ⇧ extends from the anchor.
    func click(_ appID: Int, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.shift), let anchor = selectionAnchor {
            let rows = visibleIDs
            if let a = rows.firstIndex(of: anchor), let b = rows.firstIndex(of: appID) {
                let range = Set(rows[min(a, b)...max(a, b)])
                selection = modifiers.contains(.command) ? selection.union(range) : range
                return
            }
        }
        if modifiers.contains(.command) {
            if selection.contains(appID) { selection.remove(appID) } else { selection.insert(appID) }
        } else {
            selection = [appID]
        }
        selectionAnchor = appID
    }

    func clearSelection() {
        selection = []
        selectionAnchor = nil
    }

    func selectAll() {
        selection = Set(visibleIDs)
    }

    /// Arrow keys: move the selection one row, or extend it with ⇧.
    func moveSelection(by delta: Int, extend: Bool) {
        let rows = visibleIDs
        guard !rows.isEmpty else { return }
        let current = selectionAnchor.flatMap { rows.firstIndex(of: $0) }
            ?? (delta > 0 ? rows.lastIndex(where: selection.contains) : rows.firstIndex(where: selection.contains))
        let next: Int
        if let current {
            next = min(max(current + delta, 0), rows.count - 1)
        } else {
            next = delta > 0 ? 0 : rows.count - 1
        }
        if extend {
            selection.insert(rows[next])
            selectionAnchor = rows[next]
        } else {
            selection = [rows[next]]
            selectionAnchor = rows[next]
        }
    }

    /// Left / right arrows collapse or expand the selected games, like the outline view.
    func setSelectionExpanded(_ open: Bool) {
        for game in games where selection.contains(game.appID) {
            setExpanded(game.appID, open)
        }
    }

    /// What a context menu acts on: the clicked row when it is outside the selection,
    /// else the whole selection (Finder behavior).
    func contextTargets(for appID: Int) -> [Int] {
        guard selection.contains(appID) else { return [appID] }
        return visibleIDs.filter { selection.contains($0) }
    }

    // MARK: Remove

    func removeSelection() {
        remove(visibleIDs.filter { selection.contains($0) })
    }

    // A base game takes its nested DLC with it; a DLC row goes alone. Selection can mix
    // both. The store owns the change (removeApps drops each app's depot-key group).
    func remove(_ targets: [Int]) {
        guard !targets.isEmpty else { NSSound.beep(); return }
        var removed = Set<Int>()
        for id in targets {
            if let game = game(id) {
                removed.insert(id)
                removed.formUnion(game.dlc)
            } else if appIDs.contains(id) {
                removed.insert(id)
            }
        }
        guard !removed.isEmpty else { NSSound.beep(); return }

        let removedList = appIDs.filter { removed.contains($0) }
        guard confirmRemoval(removedList) else { return }
        guard performRemoval(removedList) else { return }
        rebuildTree()
    }

    private func confirmRemoval(_ removed: [Int]) -> Bool {
        let baseGames = removed.filter { dlcCount(for: $0) > 0 }
        if let game = baseGames.first, removed.count > 1 {
            let n = dlcCount(for: game)
            return confirm(
                "Remove \(displayName(for: game)) and its \(n) DLC?",
                "This removes the game and its DLC from the macSteam "
                    + "configuration. macSteam will no longer unlock the title.",
                confirmTitle: "Remove")
        }
        let names = ListFormatter.localizedString(byJoining: removed.map { displayName(for: $0) })
        let titleNoun = removed.count > 1 ? "these titles" : "the title"
        return confirm(
            "Remove \(names)?",
            "This removes \(names) from the macSteam configuration. "
                + "macSteam will no longer unlock \(titleNoun).",
            confirmTitle: "Remove")
    }

    private func performRemoval(_ ids: [Int]) -> Bool {
        var ok = true
        persisting {
            do { try store.removeApps(ids) } catch { ok = false; throw error }
        }
        return ok
    }

    private func persisting(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            NSSound.beep()
            presentAlert("Couldn’t save config", error.localizedDescription, style: .warning)
        }
    }

    /// Title of the Remove item for these rows (context menu and the card's button).
    func removeTitle(for targets: [Int]) -> String {
        if targets.count == 1 {
            let id = targets[0]
            let name = displayName(for: id)
            if let game = game(id), !game.dlc.isEmpty { return "Remove \(name) and \(game.dlc.count) DLC" }
            return "Remove \(name)"
        }
        return "Remove \(targets.count) Items"
    }

    // MARK: Properties & OnlineFix

    func openProperties(appID: Int) {
        if let existing = propertiesWindows[appID] {
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = AppsPropertiesWindowController(appID: appID, gameName: displayName(for: appID))
        controller.onClose = { [weak self] in self?.propertiesWindows[appID] = nil }
        propertiesWindows[appID] = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// OnlineFix… is offered for a listed game (not a nested DLC), and never for
    /// Spacewar (480) itself.
    func canOpenOnlineFix(_ appID: Int) -> Bool {
        game(appID) != nil && (1...0xffffff).contains(appID) && appID != 480
    }

    /// Opens the game in the merged OnlineFix Manager, which owns the list, the
    /// game-file fixes and the per-game routing settings.
    func openInOnlineFixManager(appID: Int) {
        OnlineFixEmbed.prepareGame(appID: appID, name: displayName(for: appID))
        NotificationCenter.default.post(
            name: OnlineFixHandoff.notification, object: nil,
            userInfo: [OnlineFixHandoff.appIDKey: appID])
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Row size

    func setRowHeight(_ value: CGFloat) {
        var h = min(max(value.rounded(), Self.minRowHeight), Self.maxRowHeight)
        if abs(h - Self.defaultRowHeight) <= Self.snapDistance { h = Self.defaultRowHeight }
        guard h != rowHeight else { return }
        rowHeight = h
        UserDefaults.standard.set(Double(h), forKey: Self.rowHeightDefaultsKey)
    }

    func resetRowHeight() { setRowHeight(Self.defaultRowHeight) }

    private func externalRowHeightChanged() {
        let h = Self.loadRowHeight()
        guard h != rowHeight else { return }
        withAnimation(.spring(duration: 0.35, bounce: 0.2)) { rowHeight = h }
    }

    private static func loadRowHeight() -> CGFloat {
        let stored = UserDefaults.standard.double(forKey: rowHeightDefaultsKey)
        guard stored > 0 else { return defaultRowHeight }
        return min(max(CGFloat(stored), minRowHeight), maxRowHeight)
    }
}

// MARK: - File > Remove (⌘⌫) bridge

/// File > Remove sends `removeApps:` with a nil target. This responder sits in the main
/// window's responder chain (right after the window) while the Apps page is on screen,
/// so the menu item finds it whatever view has focus, and greys out with no selection.
/// It also answers Edit > Select All when nothing earlier in the chain does.
@MainActor
final class AppsCommandResponder: NSResponder, NSMenuItemValidation {
    var onRemove: () -> Void = {}
    var canRemove: () -> Bool = { false }
    var onSelectAll: () -> Void = {}

    private weak var installedWindow: NSWindow?
    private var hostCount = 0

    @objc func removeApps(_ sender: Any?) {
        onRemove()
    }

    override func selectAll(_ sender: Any?) {
        onSelectAll()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(removeApps(_:)) { return canRemove() }
        return true
    }

    /// Counted, so a page fading out during a page transition can't pull the responder
    /// out from under the page fading in.
    func attach(to window: NSWindow) {
        hostCount += 1
        guard installedWindow == nil else { return }
        nextResponder = window.nextResponder
        window.nextResponder = self
        installedWindow = window
    }

    func detach() {
        hostCount = max(0, hostCount - 1)
        guard hostCount == 0, let window = installedWindow else { return }
        var link: NSResponder? = window
        while let current = link {
            if current.nextResponder === self {
                current.nextResponder = nextResponder
                break
            }
            link = current.nextResponder
        }
        nextResponder = nil
        installedWindow = nil
    }
}

/// Invisible view that puts the page's AppsCommandResponder into its window's responder
/// chain for as long as the page is in the window.
struct AppsResponderBridge: NSViewRepresentable {
    let responder: AppsCommandResponder

    func makeNSView(context: Context) -> AppsResponderHostView {
        AppsResponderHostView(responder: responder)
    }

    func updateNSView(_ view: AppsResponderHostView, context: Context) {}
}

final class AppsResponderHostView: NSView {
    private let responder: AppsCommandResponder
    private var attached = false

    init(responder: AppsCommandResponder) {
        self.responder = responder
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if attached, newWindow !== window {
            responder.detach()
            attached = false
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if !attached, let window {
            responder.attach(to: window)
            attached = true
        }
    }
}
