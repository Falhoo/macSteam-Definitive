import AppKit
import Foundation

/// Steam client discovery, compatibility tools, bundled resources and signing.
enum Steam {

    static let bundleIdentifier = "com.valvesoftware.steam"

    // MARK: - Status

    static func isRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    /// The compatibility tool a game is pinned to, if any, read from Steam's own
    /// config. A pinned tool is how Steam runs the Windows build, so it outranks the
    /// folder: a game that ships both builds keeps the Mac one on disk underneath.
    static func forcedCompatTool(appID: Int) -> String? {
        let users = (try? Paths.fm.contentsOfDirectory(
            at: Paths.steamSupport.appendingPathComponent("userdata", isDirectory: true),
            includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for user in users {
            let file = user.appendingPathComponent("config/localconfig.vdf")
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  let mapping = text.range(of: "\"CompatToolMapping\"") else { continue }
            let rest = text[mapping.upperBound...]
            guard let block = rest.range(of: "\"\\(appID)\"") else { continue }
            let body = rest[block.upperBound...].prefix(400)
            guard let name = body.range(of: "\"name\""),
                  let value = body[name.upperBound...].range(of: "\"[^\"]*\"") else { continue }
            let tool = body[name.upperBound...][value].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !tool.isEmpty { return tool }
        }
        return nil
    }

    /// The newest NotProton compatibility tool installed for Steam, e.g.
    /// "notproton-26.3". Empty when NotProton is not installed.
    static func notProtonTool() -> String? {
        let dir = Paths.steamSupport.appendingPathComponent("compatibilitytools.d", isDirectory: true)
        let names = (try? Paths.fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return names
            .filter { name in
                name.lowercased().hasPrefix("notproton")
                    && Paths.fm.fileExists(atPath: dir.appendingPathComponent(name).path)
            }
            .sorted()
            .last
    }

    // MARK: - Resources

    static func bundledResource(_ name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: nil),
           Paths.fm.fileExists(atPath: url.path) {
            return url
        }
        if let res = Bundle.main.resourceURL {
            let url = res.appendingPathComponent(name)
            if Paths.fm.fileExists(atPath: url.path) { return url }
        }
        // Running from a plain build directory: look in ./vendor next to the package.
        let packageRoot = URL(fileURLWithPath: Paths.fm.currentDirectoryPath)
        let dev = packageRoot.appendingPathComponent("vendor").appendingPathComponent(name)
        if Paths.fm.fileExists(atPath: dev.path) { return dev }
        return nil
    }

    // MARK: - Signing

    static func codesign(_ url: URL) throws {
        let result = Shell.run("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", url.path])
        guard result.code == 0 else {
            throw ManagerError("codesign failed: \(result.err.isEmpty ? result.out : result.err)")
        }
        let verify = Shell.run("/usr/bin/codesign", ["--verify", "--strict", url.path])
        guard verify.code == 0 else {
            throw ManagerError("Steam.app failed signature verification: \(verify.err.isEmpty ? verify.out : verify.err)")
        }
    }

    static func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}
