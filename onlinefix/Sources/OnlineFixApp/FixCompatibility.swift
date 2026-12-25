// Whether an OnlineFix is likely to work for a game, decided from the game's own
// files before anything is downloaded.
//
// A fix can install perfectly and still never connect: games whose online play
// runs on Photon with their own authentication (R.E.P.O. is one) only work when
// OnlineFix's in-game patch applies, which is not the case everywhere. Rather
// than let someone install and then find out, the check reports what it can see
// and the caller asks before going ahead.
import Darwin
import Foundation

/// How likely a fix is to make the game's online play work.
public enum FixCompatibilityVerdict: String, Codable, Sendable {
    /// Nothing in the game folder says the fix cannot work.
    case works
    /// It may install and still not connect; ask the player first.
    case risky
    /// It cannot work at all (native macOS build, game not installed).
    case unsupported
}

/// The message shown for Xbox Live / Microsoft Store (GDK) games: the game launches,
/// but signing in to Microsoft is not possible under Wine.
public let onlineFixXboxLiveMessage =
    "this game will launch but u cant sign in due to microsoft sign in stuff"

/// The result of looking at a game before installing an OnlineFix.
public struct FixCompatibilityCheck: Codable, Sendable {
    public let verdict: String
    public let title: String
    public let reason: String
    /// True when the player has to say yes before the install starts.
    public let needsConfirmation: Bool

    public init(verdict: FixCompatibilityVerdict, title: String, reason: String) {
        self.verdict = verdict.rawValue
        self.title = title
        self.reason = reason
        self.needsConfirmation = verdict != .works
    }
}

enum FixCompatibility {

    /// Photon ships these managed assemblies; a game folder with them runs its
    /// online play on Photon rather than Steam's own networking.
    static let photonAssemblies: Set<String> = [
        "photonrealtime.dll", "photonunitynetworking.dll", "photon3unity3d.dll",
        "photonvoice.dll", "photonchat.dll",
    ]

    /// The Microsoft Store (GDK) runtime's files. These only show the game ships
    /// (or had installed) GDK support files: PEAK ships Unity's GDK package on its
    /// Steam build but signs in through Photon/Steam and never needs a Microsoft
    /// account. Use `requiresMicrosoftSignIn(folder:)` to decide whether the
    /// sign-in warning applies.
    static let gdkFiles: Set<String> = [
        "unity.microsoft.gdk.dll", "xgameruntime.dll", "gamingservices.dll",
        "gamingservicesnet.dll", "appxmanifest.xml", "gdk_helper.bat",
        "wdapp.exe", "xsapi.dll",
    ]

    /// Files the game or the fix carries that describe the GDK runtime, not what
    /// the game asks the player to sign in with.
    private static let signInScanExcludedNames: Set<String> = [
        "unity.microsoft.gdk.dll", "unity.microsoft.gdk.tools.dll",
        "xgameruntime.dll", "gamingservices.dll", "gamingservicesnet.dll",
        "appxmanifest.xml", "gdk_helper.bat", "wdapp.exe", "xsapi.dll",
        "onlinefix64.dll", "onlinefix.dll", "onlinefix.ini", "onlinefix.url",
        "dlllist.txt", "winmm.dll", "winhttp.dll", "version.dll", "dinput8.dll",
        "custom.dll", "custom.net", "steamoverlay64.dll", "stubdrm64.dll",
        "stubdrm.dll", "steam_api64.dll", "steam_api.dll", "unityplayer.dll",
        "mono-2.0-bdwgc.dll", "monobleedingedge.dll", "mscorlib.dll",
    ]

    /// Game text that says the player has to sign in with a Microsoft account or
    /// Xbox Live to play. Matched case-insensitively in small chunks, so the
    /// uppercase Unreal text tables and mixed-case C# literals hit the same list.
    private static let microsoftSignInPhrases: [String] = [
        "UMG_XBLLogin", "SIGN IN FOR ONLINE CO-OP", "SIGN IN FOR CROSS-PLATFORM PLAY",
        "SIGN IN WITH A MICROSOFT ACCOUNT", "SIGN IN WITH YOUR MICROSOFT ACCOUNT",
        "SIGN IN TO YOUR MICROSOFT ACCOUNT", "SIGN IN TO XBOX LIVE",
        "SIGN IN WITH XBOX LIVE", "Microsoft Account sign-in",
        "Checking privileges with server",
    ]

    private static let microsoftSignInNeedles: [[UInt8]] = microsoftSignInPhrases.map {
        Array($0.lowercased().utf8)
    }

    /// Microsoft's own sign-in strings often use "Microsoft Account" in a sentence.
    /// Requiring a second sign-in/Xbox word keeps optional "link your account"
    /// settings from looking like a mandatory sign-in.
    private static let microsoftAccountNeedle: [UInt8] =
        Array("microsoft account".utf8)

    private static let microsoftAccountContext: [[UInt8]] = [
        "sign in", "sign-in", "xuid", "gamertag", "xbox live",
    ].map { Array($0.utf8) }

    private static let signInTextExtensions: Set<String> = [
        "json", "txt", "ini", "cfg", "xml", "locres", "csv", "manifest",
    ]

    /// Engine/system libraries that carry no game-specific sign-in requirement.
    private static let signInScanExcludedPrefixes: [String] = [
        "system.", "unityengine", "unity.", "d3d12", "d3dcompiler", "dxgi", "dxil",
        "eossdk", "libcef", "api-ms-", "vcruntime", "msvcp", "ucrtbase", "mono-",
        "steam_api", "steamworks", "gameoverlay", "steamoverlay", "xinput",
        "winmm", "winhttp", "version.", "dinput8", "discord", "gamingoverlay",
        "opengl", "vulkan", "nv", "amd", "mozglue", "nss", "softokn", "freebl",
    ]

    private struct SignInScanCandidate {
        let url: URL
        let size: Int64
        let isPak: Bool
    }

    private final class SignInCache: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: Bool] = [:]

        func value(for key: String) -> Bool? {
            lock.lock()
            defer { lock.unlock() }
            return values[key]
        }

        func store(_ value: Bool, for key: String) {
            lock.lock()
            defer { lock.unlock() }
            values[key] = value
        }
    }

    private static let signInCache = SignInCache()

    /// Anti-cheat that OnlineFix and Wine cannot satisfy.
    static let antiCheatFiles: Set<String> = [
        "easyanticheat.exe", "easyanticheat_x64.dll", "easyanticheat.dll",
        "easyanticheat_eos.dll", "battleye.dll", "beservice.exe", "beclient.dll",
        "beclient_x64.dll",
    ]

    /// Deep enough for a managed assembly inside an engine tree.
    static let maxDepth = 6

    static func check(appID: Int, name: String, folder: URL?) -> FixCompatibilityCheck {
        guard let folder else {
            return FixCompatibilityCheck(
                verdict: .unsupported,
                title: "Install the game in Steam first",
                reason: "OnlineFix needs the game folder to put its files in.")
        }

        if let bundle = FixInstaller.nativeMacBundle(in: folder) {
            // A Mac build loads none of the fix's files, but the Photon app id it
            // connects to sits in its own data, and that is the part that makes a
            // Photon game meet other players. Where it can be read, the fix is
            // written into the bundle instead of copied beside it.
            let patch = MacBundlePatch.state(of: bundle)
            if patch.canPatch || SomeAppPhotonPatches.supportsNativeMac(appID: appID) {
                return FixCompatibilityCheck(
                    verdict: .works,
                    title: "The fix goes into the Mac build's own files",
                    reason: "Steam installed the native macOS build of \(name) "
                        + "(\(bundle.lastPathComponent)). OnlineFix's Windows DLLs cannot load "
                        + "into it, but its Photon app id is in the bundle's data, so installing "
                        + "replaces that id with OnlineFix's and signs the game again. "
                        + patch.summary)
            }
            return FixCompatibilityCheck(
                verdict: .unsupported,
                title: "OnlineFix cannot work here",
                reason: "Steam installed the native macOS build of \(name) "
                    + "(\(bundle.lastPathComponent)), and OnlineFix only patches Windows game files. "
                    + "In Steam, open the game's Properties, Compatibility, force the Windows "
                    + "version, and try again.")
        }

        let found = markers(in: folder)

        if found.contains(where: { antiCheatFiles.contains($0) }) {
            return FixCompatibilityCheck(
                verdict: .risky,
                title: "OnlineFix may not work here",
                reason: "This game uses an anti-cheat that OnlineFix and Wine cannot satisfy "
                    + "(Easy Anti-Cheat or BattlEye). The fix can be installed, but joining a "
                    + "protected server will still be refused.")
        }

        if requiresMicrosoftSignIn(folder: folder) {
            return FixCompatibilityCheck(
                verdict: .works,
                title: onlineFixXboxLiveMessage,
                reason: "\(name) requires Microsoft Account / Xbox Live sign-in to play. "
                    + "The game will launch with the bundled Xbox GDK layer, but signing in to "
                    + "Microsoft does not work under Wine.")
        }

        // A Steam build can ship Unity's GDK support DLL and get a GDK repair
        // package (PEAK) without ever asking the player for a Microsoft account.
        // Its online play is Steam/Photon, so do not send it to the Photon
        // confirmation gate just because the GDK files are present.
        if found.contains(where: { gdkFiles.contains($0) }) {
            return FixCompatibilityCheck(
                verdict: .works,
                title: "OnlineFix should work",
                reason: "The game ships Xbox GDK support files but does not require a "
                    + "Microsoft account to play, so OnlineFix can be installed normally.")
        }

        if found.contains(where: { photonAssemblies.contains($0) }) {
            return FixCompatibilityCheck(
                verdict: .risky,
                title: "Heads up, this game runs on Photon",
                reason: "im pretty damn sure that onlinefix will work for this game, but it runs "
                    + "on photon so I dont really, know, just giving you this now, incase it "
                    + "doesnt work.")
        }

        return FixCompatibilityCheck(
            verdict: .works,
            title: "OnlineFix should work",
            reason: "The game is a Windows build and nothing in its files blocks the fix.")
    }

    /// True when the game ships the Microsoft Store (GDK) runtime files. This is
    /// not the same as requiring Microsoft sign-in: PEAK ships Unity's GDK DLL and
    /// works through Steam/Photon.
    static func isGDK(folder: URL?) -> Bool {
        guard let folder else { return false }
        return !markers(in: folder).isDisjoint(with: gdkFiles)
    }

    /// True when the game's own content or binaries contain Microsoft Account /
    /// Xbox Live sign-in requirements. Runtime files such as Unity's GDK DLL,
    /// xsapi.dll, wdapp.exe and the OnlineFix payload are deliberately ignored:
    /// they are present in PEAK even though PEAK signs in through Steam/Photon and
    /// does not need a Microsoft account.
    static func requiresMicrosoftSignIn(folder: URL?) -> Bool {
        guard let folder else { return false }
        let key = folder.standardizedFileURL.path
        if let cached = signInCache.value(for: key) { return cached }
        let result = scanForMicrosoftSignIn(in: folder)
        signInCache.store(result, for: key)
        return result
    }

    private static func scanForMicrosoftSignIn(in folder: URL) -> Bool {
        let candidates = signInScanCandidates(in: folder)
        for candidate in candidates where containsSignInMarkers(at: candidate.url) {
            return true
        }
        return false
    }

    /// The files worth reading for sign-in UI/API strings, in the order that finds
    /// a match quickly. Paks come first because Unreal keeps its text tables there,
    /// and `pakchunk0` is the chunk that usually holds the login UI. Small files
    /// are ordered by size so a probe does not read a large asset first.
    private static func signInScanCandidates(in folder: URL) -> [SignInScanCandidate] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }

        var candidates: [SignInScanCandidate] = []
        for case let url as URL in enumerator {
            if enumerator.level > maxDepth {
                enumerator.skipDescendants()
                continue
            }
            let name = url.lastPathComponent.lowercased()
            if signInScanExcludedNames.contains(name) { continue }
            if signInScanExcludedPrefixes.contains(where: { name.hasPrefix($0) }) { continue }
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            let size = Int64(values.fileSize ?? 0)
            guard size > 0 else { continue }
            let ext = url.pathExtension.lowercased()
            if ext == "pak" {
                candidates.append(SignInScanCandidate(url: url, size: size, isPak: true))
            } else if ext == "exe" || ext == "dll" {
                if size <= 128 * 1024 * 1024 {
                    candidates.append(SignInScanCandidate(url: url, size: size, isPak: false))
                }
            } else if ext == "dat" || name == "globalgamemanagers" {
                if size <= 64 * 1024 * 1024 {
                    candidates.append(SignInScanCandidate(url: url, size: size, isPak: false))
                }
            } else if ext == "assets" || ext == "resource" {
                if size <= 16 * 1024 * 1024 {
                    candidates.append(SignInScanCandidate(url: url, size: size, isPak: false))
                }
            } else if signInTextExtensions.contains(ext), size <= 8 * 1024 * 1024 {
                candidates.append(SignInScanCandidate(url: url, size: size, isPak: false))
            }
        }

        let paks = candidates.filter(\.isPak).sorted { a, b in
            let a0 = a.url.lastPathComponent.lowercased().hasPrefix("pakchunk0")
            let b0 = b.url.lastPathComponent.lowercased().hasPrefix("pakchunk0")
            if a0 != b0 { return a0 }
            return a.size < b.size
        }
        let others = candidates.filter { !$0.isPak }.sorted { $0.size < $1.size }
        return paks + others
    }

    private static func containsSignInMarkers(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let chunkSize = 4 * 1024 * 1024
        let maxNeedle = (microsoftSignInNeedles + [microsoftAccountNeedle]
            + microsoftAccountContext).map(\.count).max() ?? 1
        let overlap = max(0, maxNeedle - 1)
        var carry: [UInt8] = []
        var lower: [UInt8] = []
        var sawMicrosoftAccount = false

        while true {
            let data: Data
            do {
                guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else {
                    break
                }
                data = chunk
            } catch {
                return false
            }
            let count = carry.count + data.count
            if lower.count < count { lower = [UInt8](repeating: 0, count: count) }
            for (index, byte) in carry.enumerated() { lower[index] = byte }
            let base = carry.count
            data.withUnsafeBytes { raw in
                let bytes = raw.bindMemory(to: UInt8.self)
                for index in 0..<bytes.count {
                    let byte = bytes[index]
                    lower[base + index] = (byte >= 65 && byte <= 90) ? byte + 32 : byte
                }
            }

            let hit = lower.withUnsafeBytes { buffer -> Bool in
                guard let pointer = buffer.baseAddress else { return false }
                for needle in microsoftSignInNeedles {
                    let found = needle.withUnsafeBytes { needleBytes in
                        memmem(pointer, count, needleBytes.baseAddress, needleBytes.count) != nil
                    }
                    if found { return true }
                }
                let hasAccount = microsoftAccountNeedle.withUnsafeBytes { needleBytes in
                    memmem(pointer, count, needleBytes.baseAddress, needleBytes.count) != nil
                }
                if hasAccount { sawMicrosoftAccount = true }
                if sawMicrosoftAccount {
                    for context in microsoftAccountContext {
                        let found = context.withUnsafeBytes { contextBytes in
                            memmem(pointer, count, contextBytes.baseAddress, contextBytes.count) != nil
                        }
                        if found { return true }
                    }
                }
                return false
            }
            if hit { return true }

            if count > overlap {
                carry = Array(lower[(count - overlap)..<count])
            } else {
                carry = Array(lower[0..<count])
            }
        }
        return false
    }

    /// Lowercased file names in the game folder, at the depth OnlineFix files live.
    private static func markers(in folder: URL) -> Set<String> {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }

        var names: Set<String> = []
        for case let url as URL in enumerator {
            if enumerator.level > maxDepth {
                enumerator.skipDescendants()
                continue
            }
            let name = url.lastPathComponent.lowercased()
            guard photonAssemblies.contains(name) || antiCheatFiles.contains(name)
                || gdkFiles.contains(name) else { continue }
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                names.insert(name)
            }
        }
        return names
    }
}
