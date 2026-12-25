import AppKit
import Darwin
import Foundation

/// A macOS privacy permission macSteam may be missing when it tries to install.
enum InstallPermission: String, CaseIterable {
    case appManagement
    case fullDiskAccess

    var title: String {
        switch self {
        case .appManagement: return "App Management"
        case .fullDiskAccess: return "Full Disk Access"
        }
    }

    var explanation: String {
        switch self {
        case .appManagement:
            return "Lets macSteam update Steam and install its libraries and game fixes."
        case .fullDiskAccess:
            return "Lets macSteam and its helpers read protected files, including the controller Bluetooth helper."
        }
    }

    /// Opens the matching pane in System Settings.
    var settingsURL: URL {
        switch self {
        case .appManagement:
            return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AppBundles")!
        case .fullDiskAccess:
            return URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!
        }
    }
}

enum InstallPermissionCheck {
    /// Opening this file succeeds only when the app has Full Disk Access. macOS
    /// protects it even though its POSIX permissions look readable.
    static let fullDiskAccessProbe = "/Library/Application Support/com.apple.TCC/TCC.db"

    static func canOpen(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY)
        if fd >= 0 {
            close(fd)
            return true
        }
        return false
    }

    static func hasFullDiskAccess(probe: String = fullDiskAccessProbe) -> Bool {
        guard FileManager.default.fileExists(atPath: probe) else { return true }
        return canOpen(probe)
    }

    static func hasAppManagement() -> Bool {
        guard FileManager.default.fileExists(atPath: Paths.steamApp.path) else { return false }
        do {
            try SteamInstaller.ensureModifiable()
            return true
        } catch {
            return false
        }
    }

    static func missingPermissions() -> [InstallPermission] {
        var missing: [InstallPermission] = []
        if !hasAppManagement() { missing.append(.appManagement) }
        if !hasFullDiskAccess() { missing.append(.fullDiskAccess) }
        return missing
    }

    /// Tells the player which permissions are missing before installing. Returns
    /// true when Install should go ahead, including when they choose Install Anyway.
    @MainActor
    static func confirmBeforeInstall() -> Bool {
        let missing = missingPermissions()
        guard !missing.isEmpty else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = missing.count == 1
            ? "macSteam needs \(missing[0].title) to install"
            : "macSteam needs App Management and Full Disk Access to install"
        alert.informativeText = missing.map { "• \($0.title): \($0.explanation)" }.joined(separator: "\n\n")
            + "\n\nTurn macSteam on in System Settings › Privacy & Security › "
            + (missing.count == 1 ? missing[0].title : "App Management and Full Disk Access")
            + ", then try Install again. If macOS asks you to quit and reopen macSteam after changing a permission, do so first. "
            + "If macSteam is already listed and on, turn it off and back on (or remove it and add it again) so macOS records this build."
        for permission in missing {
            alert.addButton(withTitle: "Open \(permission.title)…")
        }
        alert.addButton(withTitle: "Install Anyway")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        if index >= 0 && index < missing.count {
            NSWorkspace.shared.open(missing[index].settingsURL)
            return false
        }
        return index == missing.count
    }
}
