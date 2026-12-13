// Sparkle auto-update lifecycle
import AppKit
import Combine
import Sparkle

/// Updates come from the combined macSteam + NotProton feed named by `SUFeedURL` in the
/// app's Info.plist (build.sh writes it). Each update is checked against `SUPublicEDKey`
/// before it is installed, because the app itself is only ad-hoc signed.
///
/// Sparkle does the work; this is the part the app can see. It is also the updater's
/// delegate, so the little badge in the window's corner can say what is going on —
/// looking, a new version found, downloading, ready to restart — instead of the player
/// having to go looking in a menu for it.
@MainActor
final class UpdaterManager: NSObject, ObservableObject {
    static let shared = UpdaterManager()

    /// What the corner badge shows. Sparkle runs the update itself; this mirrors it.
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String)
        case downloading(version: String)
        case ready(version: String)
        case failed(String)

        var version: String? {
            switch self {
            case .available(let version), .downloading(let version), .ready(let version): version
            case .idle, .checking, .upToDate, .failed: nil
            }
        }
    }

    private var controller: SPUStandardUpdaterController!

    @Published var canCheckForUpdates = false
    @Published private(set) var state: State = .idle
    /// Set once a check has finished, so the badge can stop spinning.
    @Published private(set) var lastChecked: Date?

    /// A build without a feed or a key (a `swift run` dev build, or an older build.sh)
    /// cannot update; starting Sparkle there would only show an error.
    let isConfigured: Bool = {
        let info = Bundle.main.infoDictionary ?? [:]
        let feed = (info["SUFeedURL"] as? String) ?? ""
        let key = (info["SUPublicEDKey"] as? String) ?? ""
        return !feed.isEmpty && !key.isEmpty
    }()

    /// Three hours: often enough that a release reaches people the same day, seldom
    /// enough that GitHub is asked for a feed nobody needs.
    private static let checkInterval: TimeInterval = 3 * 60 * 60

    var automaticallyChecksForUpdates: Bool {
        get { isConfigured && controller.updater.automaticallyChecksForUpdates }
        set {
            guard isConfigured else { return }
            controller.updater.automaticallyChecksForUpdates = newValue
        }
    }

    /// Whether a found update is fetched without being asked. On by default: the badge
    /// turns into "Restart to update" on its own, and the update installs when the app
    /// quits even if nobody clicks it.
    var automaticallyDownloadsUpdates: Bool {
        get { isConfigured && controller.updater.automaticallyDownloadsUpdates }
        set {
            guard isConfigured else { return }
            controller.updater.automaticallyDownloadsUpdates = newValue
        }
    }

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        controller.updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
    }

    func start() {
        guard isConfigured else { return }
        let defaults = UserDefaults.standard
        // The first launch decides; after that the Settings switches are the truth.
        if defaults.object(forKey: "macsteam.updateDefaultsApplied") == nil {
            defaults.set(true, forKey: "macsteam.updateDefaultsApplied")
            controller.updater.automaticallyChecksForUpdates = true
            controller.updater.automaticallyDownloadsUpdates = true
            controller.updater.updateCheckInterval = Self.checkInterval
        }
        controller.startUpdater()
        // A quiet look at launch too: an update that landed while the app was closed
        // should be on the badge before the player does anything.
        if controller.updater.automaticallyChecksForUpdates, lastChecked == nil {
            checkInBackground()
        }
    }

    /// The badge's click. A found update opens Sparkle's own window (which is where
    /// "Install and Relaunch" lives); with nothing to install it just says so.
    func checkForUpdates() {
        guard isConfigured else {
            let alert = NSAlert()
            alert.messageText = "This build can't update itself"
            alert.informativeText = "It was built without an update feed or signing key. "
                + "To update, download and install a newer macSteam release."
            alert.addButton(withTitle: "OK")
            alert.runModal()
            return
        }
        state = .checking
        controller.checkForUpdates(nil)
    }

    /// Looks without taking over the screen. Sparkle still shows its own window when it
    /// finds something and the update is set to download automatically.
    func checkInBackground() {
        guard isConfigured, canCheckForUpdates else { return }
        if case .downloading = state { return }
        controller.updater.checkForUpdatesInBackground()
    }

    /// What the badge and its tooltip say, in the player's terms.
    var statusText: String {
        if !isConfigured { return "This build cannot update itself" }
        switch state {
        case .idle:
            return "Check for updates"
        case .checking:
            return "Looking for updates…"
        case .upToDate:
            return "macSteam is up to date"
        case .available(let version):
            return "macSteam \(version) is available"
        case .downloading(let version):
            return "Downloading macSteam \(version)…"
        case .ready(let version):
            return "macSteam \(version) is ready: restart to finish"
        case .failed(let why):
            return "Update check failed: \(why)"
        }
    }
}

// MARK: - What Sparkle is doing

extension UpdaterManager: SPUUpdaterDelegate {
    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in self.state = .available(version: version) }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        // This one is only called with "no update found": the feed was read and there
        // is nothing newer, which is worth saying.
        Task { @MainActor in
            self.lastChecked = Date()
            self.state = .upToDate
        }
    }

    nonisolated func updater(_ updater: SPUUpdater,
                             willDownloadUpdate item: SUAppcastItem,
                             with request: NSMutableURLRequest) {
        let version = item.displayVersionString
        Task { @MainActor in self.state = .downloading(version: version) }
    }

    nonisolated func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in self.state = .ready(version: version) }
    }

    nonisolated func updater(_ updater: SPUUpdater,
                             failedToDownloadUpdate item: SUAppcastItem,
                             error: Error) {
        let why = error.localizedDescription
        Task { @MainActor in self.state = .failed(why) }
    }

    nonisolated func userDidCancelDownload(_ updater: SPUUpdater) {
        Task { @MainActor in self.state = .idle }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in self.state = .ready(version: version) }
    }

    nonisolated func updater(_ updater: SPUUpdater,
                             didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
                             error: Error?) {
        // "You're up to date" arrives here as an error too: Sparkle words it that way
        // in the feed's own terms, and it is not a failure.
        let code = (error as NSError?)?.code
        let why = error?.localizedDescription
        let noUpdate = code == Int(SUError.noUpdateError.rawValue)
        // A check that failed says so only when the player asked for it; a background
        // check that could not reach GitHub is not worth a badge of its own.
        let asked = updateCheck == .updates
        Task { @MainActor in
            self.lastChecked = Date()
            if noUpdate {
                self.state = .upToDate
            } else if let why, asked || self.state == .checking {
                self.state = .failed(why)
            } else if self.state == .checking {
                self.state = .idle
            }
        }
    }
}
