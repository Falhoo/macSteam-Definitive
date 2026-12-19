import Foundation

/// Resolves the warning shown beside a game without doing file and log scans
/// while SwiftUI is building the row. AppModel computes these on its refresh worker.
enum FixWarning {
    static func resolve(appID: Int, games: [ManagedGame], fixes: [FixRecord],
                        candidates: [PhotonPatch.Candidate]) -> String? {
        if let fix = fixes.first(where: { $0.id == appID }) {
            if case .missing = FixInstaller.state(of: fix) {
                return "Fix files are missing or were replaced, reinstall it"
            }
            if let issue = FixInstaller.gdkIssue(for: fix) { return issue }
        }

        let game = games.first { $0.id == appID }
        let name = game?.name ?? ""
        let folder = Store.gameFolder(for: appID, name: name)

        // A patchable Mac build is fixed in place; the Windows files in its fix
        // record do not affect the native build.
        if fixes.contains(where: { $0.id == appID }),
           let mac = MacAppFix.status(gameFolder: folder),
           MacBundlePatch.state(in: folder) == nil {
            return mac.message
        }

        let fix = fixes.first { $0.id == appID }
        let installed = fix.map(FixInstaller.isInstalled) ?? false
        let status = PhotonFix.status(gameFolder: folder, fixInstalled: installed,
                                      appID: appID, fixFiles: fix?.files ?? [])
        if let message = status.message { return message }

        guard let folder else { return nil }
        let evidence = PhotonLog.read(gameFolder: folder,
                                      prefix: WineOverride.prefix(appID: appID))
        let isPhoton = status.isPhoton || !candidates.isEmpty || PhotonFix.isPhotonGame(in: folder)
        let profile = PhotonProfile.read(isPhoton: isPhoton, status: status,
                                         candidates: candidates, log: evidence)
        if profile.needsAttention {
            return "\(profile.title). \(profile.detail) \(profile.remedy)"
        }
        guard let evidence, evidence.isFailure else { return nil }
        return "\(evidence.title). \(evidence.detail) \(evidence.remedy)"
    }
}
