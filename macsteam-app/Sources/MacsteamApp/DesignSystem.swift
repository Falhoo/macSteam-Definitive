// Shared type scale, spacing, colors, and reusable views.

import AppKit

enum Typography {
    static var largeTitle: NSFont { .preferredFont(forTextStyle: .largeTitle) }
    static var sectionHeader: NSFont {
        .preferredFont(forTextStyle: .headline)
    }
    static var body: NSFont { .preferredFont(forTextStyle: .body) }
    static var caption: NSFont { .preferredFont(forTextStyle: .subheadline) }
}

enum Colors {
    static var cardFill: NSColor {
        NSColor(name: "cardFill") { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return dark ? NSColor(white: 1, alpha: 0.06) : .controlBackgroundColor
        }
    }
    static var hairline: NSColor { .separatorColor.withAlphaComponent(Metrics.hairlineAlpha) }
    static var secondaryText: NSColor { .secondaryLabelColor }
    static var quiet: NSColor { .tertiaryLabelColor }
}

enum Metrics {
    static let cornerRadius: CGFloat = 10
    static let hairlineAlpha: CGFloat = 0.6
}

extension NSView {
    func applyCardSurface() {
        wantsLayer = true
        layer?.cornerRadius = Metrics.cornerRadius
        layer?.borderWidth = 1
        applyCardSurfaceColors()
    }

    func applyCardSurfaceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance { [weak self] in
            self?.layer?.backgroundColor = Colors.cardFill.cgColor
            self?.layer?.borderColor = Colors.hairline.cgColor
        }
    }
}

@MainActor
func presentAlert(_ title: String, _ message: String, style: NSAlert.Style = .informational) {
    let a = NSAlert()
    a.messageText = title
    a.informativeText = message
    a.alertStyle = style
    a.runModal()
}

@MainActor
func presentAppManagementAlert() {
    let a = NSAlert()
    a.messageText = "macSteam needs permission to modify apps"
    a.informativeText = "Enable macSteam under Privacy & Security \u{203A} App Management, "
        + "then try again."
    a.alertStyle = .warning
    a.addButton(withTitle: "Open Settings")
    a.addButton(withTitle: "Cancel")
    guard a.runModal() == .alertFirstButtonReturn else { return }
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
        NSWorkspace.shared.open(url)
    }
}

/// Which macOS privacy pane unblocks writing into a game folder.
enum FileAccessGuidance {
    enum Pane: String {
        case filesAndFolders = "Privacy_FilesAndFolders"
        case fullDiskAccess = "Privacy_AllFiles"
        case appBundles = "Privacy_AppBundles"

        var title: String {
            switch self {
            case .filesAndFolders: return "Files & Folders"
            case .fullDiskAccess: return "Full Disk Access"
            case .appBundles: return "App Management"
            }
        }
        var url: URL {
            URL(string: "x-apple.systempreferences:com.apple.preference.security?\(rawValue)")!
        }
    }

    static func pane(forPath path: String, home: String = NSHomeDirectory()) -> Pane {
        if path.contains(".app/") || path.hasSuffix(".app") { return .appBundles }
        if path.hasPrefix("/Volumes/") { return .filesAndFolders }
        for folder in ["Desktop", "Documents", "Downloads"] where path.hasPrefix("\(home)/\(folder)") {
            return .filesAndFolders
        }
        return .fullDiskAccess
    }

    static func explanation(forPath path: String) -> String {
        let pane = pane(forPath: path)
        return "macOS is blocking macSteam from changing files in:\n\(path)\n\n"
            + "Allow macSteam under Privacy & Security \u{203A} \(pane.title), then try again."
            + (pane == .fullDiskAccess ? "" : " If the game folder is somewhere else, Full Disk Access also works.")
    }
}

@MainActor
func presentFileAccessAlert(path: String) {
    let pane = FileAccessGuidance.pane(forPath: path)
    let a = NSAlert()
    a.messageText = "macSteam needs permission to change this game"
    a.informativeText = FileAccessGuidance.explanation(forPath: path)
    a.alertStyle = .warning
    a.addButton(withTitle: "Open \(pane.title)")
    if pane != .fullDiskAccess { a.addButton(withTitle: "Open Full Disk Access") }
    a.addButton(withTitle: "Cancel")
    switch a.runModal() {
    case .alertFirstButtonReturn: NSWorkspace.shared.open(pane.url)
    case .alertSecondButtonReturn where pane != .fullDiskAccess: NSWorkspace.shared.open(FileAccessGuidance.Pane.fullDiskAccess.url)
    default: break
    }
}

enum StatusTone {
    case ok
    case warn
    case bad
    case neutral

    var color: NSColor {
        switch self {
        case .ok: return .systemGreen
        case .warn: return .systemOrange
        case .bad: return .systemRed
        case .neutral: return .tertiaryLabelColor
        }
    }
    var symbol: String {
        switch self {
        case .ok: return "checkmark.circle.fill"
        case .warn, .bad: return "exclamationmark.triangle.fill"
        case .neutral: return "minus"
        }
    }
}

@MainActor
func runBusy(spinner: NSProgressIndicator,
             setBusy: @escaping @MainActor (Bool) -> Void,
             refresh: @escaping @MainActor () -> Void,
             work: @escaping @Sendable () throws -> Void) {
    setBusy(true)
    spinner.startAnimation(nil)
    DispatchQueue.global(qos: .userInitiated).async {
        let result: Result<Void, Error> = Result { try work() }
        DispatchQueue.main.async {
            spinner.stopAnimation(nil)
            setBusy(false)
            if case .failure(let error) = result {
                if error is SteamInstaller.PermissionDenied {
                    presentAppManagementAlert()
                } else {
                    presentAlert("Couldn't complete", error.localizedDescription, style: .warning)
                }
            }
            refresh()
        }
    }
}
