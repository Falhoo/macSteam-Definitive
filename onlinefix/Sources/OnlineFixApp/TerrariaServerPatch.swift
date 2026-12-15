// Terraria's dedicated server environment fix, ported from SomeAppOnlineFix.
//
// Terraria's macOS bundle starts its server through a MonoKickstart shell script
// named `TerrariaServer`. The script starts the server as a child of the client,
// and so inherits macSteam's injected dylibs, which the server does not survive.
// Writing an `unset` for the two insert variables at the top of the script lets
// the server start clean. The untouched script is kept beside it as a backup.
import Foundation

enum TerrariaServerPatch {
    static let backupSuffix = ".onlinefix-backup"
    static let launcherName = "TerrariaServer"

    private static let shebang = "#!/bin/bash\n"
    private static let fix =
        "# OnlineFix: Terraria server environment fix\n"
        + "unset DYLD_INSERT_LIBRARIES STEAM_DYLD_INSERT_LIBRARIES\n"

    enum PatchError: LocalizedError {
        case notFound
        case unsupported
        case stale
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .notFound:
                "Terraria's server launcher (`TerrariaServer`) was not found in the game folder."
            case .unsupported:
                "The server launcher is not the MonoKickstart script this fix expects."
            case .stale:
                "The server launcher has changed since it was patched. Restore the "
                    + "backup, or turn the fix off and on again."
            case .failed(let reason):
                "Could not patch the server launcher: " + reason
            }
        }
    }

    struct State: Equatable {
        var script: URL?
        var isPatched: Bool = false
        var canPatch: Bool = false
        var message: String?

        static let missing = State(script: nil, isPatched: false, canPatch: false, message: nil)
    }

    private static func isSupported(_ text: String) -> Bool {
        text.hasPrefix(shebang)
            && text.contains("# MonoKickstart Shell Script")
            && text.contains("./TerrariaServer.bin.osx")
            && !text.contains("# OnlineFix: Terraria server environment fix")
    }

    private static func read(_ url: URL) -> String? {
        guard let data = (try? Data(contentsOf: url)), data.count <= 65536 else { return nil }
        guard !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The server launches from the game folder or, in an extracted build, a folder
    /// just beneath it. The search is shallow so a downloaded copy of the script is
    /// not mistaken for the one Steam starts.
    static func launcher(in folder: URL) -> URL? {
        let fm = FileManager.default
        let direct = folder.appendingPathComponent(launcherName)
        var found: [URL] = []
        if fm.fileExists(atPath: direct.path) { found.append(direct) }
        if let children = try? fm.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for child in children {
                let candidate = child.appendingPathComponent(launcherName)
                if fm.fileExists(atPath: candidate.path) { found.append(candidate) }
            }
        }
        if let supported = found.first(where: { url in read(url).map(isSupported) ?? false }) {
            return supported
        }
        return found.first
    }

    static func state(in folder: URL) -> State {
        guard let script = launcher(in: folder), let text = read(script) else { return .missing }
        let patched = text.contains("# OnlineFix: Terraria server environment fix")
        let backup = URL(fileURLWithPath: script.path + backupSuffix)
        let original = read(backup) ?? (patched ? nil : text)
        let can = patched || (original.map(isSupported) ?? false)
        return State(script: script, isPatched: patched, canPatch: can)
    }

    private static func write(_ text: String, to url: URL, mode: Int) throws {
        let temporary = URL(fileURLWithPath: url.path + ".onlinefix-\(UUID().uuidString)")
        do {
            try Data(text.utf8).write(to: temporary, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: NSNumber(value: mode & 0o777)], ofItemAtPath: temporary.path)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw PatchError.failed(error.localizedDescription)
        }
    }

    static func setEnabled(_ on: Bool, in folder: URL) throws {
        guard let script = launcher(in: folder), let current = read(script) else {
            throw PatchError.notFound
        }
        let backup = URL(fileURLWithPath: script.path + backupSuffix)
        let original = read(backup) ?? (current.contains("# OnlineFix: Terraria server environment fix") ? nil : current)
        guard let original, isSupported(original) else { throw PatchError.stale }
        guard original.count + fix.count <= 65536 else { throw PatchError.failed("launcher is too large") }

        let patched = shebang + fix + original.dropFirst(shebang.count)
        let mode = (try? FileManager.default.attributesOfItem(atPath: script.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0o755
        guard current == original || current == patched else { throw PatchError.stale }

        if on {
            if !FileManager.default.fileExists(atPath: backup.path) {
                guard (try? Data(original.utf8).write(to: backup)) != nil else {
                    throw PatchError.failed("could not write the backup")
                }
                try? FileManager.default.setAttributes(
                    [.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: backup.path)
            }
            if current != patched { try write(patched, to: script, mode: mode) }
        } else {
            if current != original { try write(original, to: script, mode: mode) }
            try? FileManager.default.removeItem(at: backup)
        }
    }
}
