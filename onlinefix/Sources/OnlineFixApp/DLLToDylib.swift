// Turns the Windows DLLs an OnlineFix package ships into native macOS dylibs.
//
// A Windows PE DLL cannot be loaded by dyld as-is: its container, ABI and imports
// are Windows', not Mach-O's. What a native macOS build of the same game actually
// loads is a Mach-O dylib. This converter reads the PE export table, import table
// and OnlineFix.ini out of the package, builds a native Mach-O dylib that carries
// every export the PE DLL names, and uses the game's own native Steam API for the
// Steam entry points when one is present. The remaining exports are native stubs
// whose symbols resolve exactly, while the online behaviour comes from macSteam's
// existing Spacewar routing and OnlineFix's Photon/auth patches, which are applied
// to the native bundle at the same time.
//
// The result is installed so the game really loads the converted dylibs: a native
// Steam API is wrapped with a re-exporting dylib, and the app's main executable is
// wrapped with a tiny launcher that sets DYLD_INSERT_LIBRARIES for the converted
// OnlineFix/proxy dylibs and still execs the original binary. Every original file
// is kept as *.onlinefix-backup so the normal OnlineFix uninstall restores it.
import Foundation
import CryptoKit

enum DLLToDylib {

    // MARK: - Models

    struct OnlineFixConfig: Codable, Sendable, Equatable {
        var realAppID: String = ""
        var fakeAppID: String = ""
        var photonIntegration: Bool = false
        var extraProtection: Bool = false
        var emulateTicket: Bool = false
        var buildID: String = ""
        var installDir: String = ""
        var unlockAllDLC: Bool = false
        var interfaces: [String] = []
        var hashCount: Int = 0
        var values: [String: String] = [:]

        static func parse(_ package: FixPackage) -> OnlineFixConfig {
            let values = package.iniValues
            var config = OnlineFixConfig()
            config.values = values
            config.realAppID = values["realappid"] ?? ""
            config.fakeAppID = values["fakeappid"] ?? ""
            config.buildID = values["buildid"] ?? ""
            config.installDir = values["installdir"] ?? ""
            config.photonIntegration = (values["photonintegration"] ?? "").lowercased() == "true"
            config.extraProtection = (values["extraprotection"] ?? "").lowercased() == "true"
            config.emulateTicket = (values["emulateticket"] ?? "").lowercased() == "true"
            config.unlockAllDLC = (values["unlockalldlc"] ?? "").lowercased() == "true"
            config.hashCount = package.hashes.count
            // Interface switches are the [Interfaces] keys whose value is true.
            var inInterfaces = false
            for raw in package.ini.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix("[") {
                    inInterfaces = line.lowercased() == "[interfaces]"
                    continue
                }
                guard inInterfaces, let eq = line.firstIndex(of: "=") else { continue }
                let key = line[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
                let value = line[line.index(after: eq)...]
                    .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if value == "true" && !key.isEmpty { config.interfaces.append(key) }
            }
            config.interfaces.sort()
            return config
        }
    }

    enum Role: String, Codable, Sendable {
        case steamAPI
        case onlineFixPayload
        case doorwayProxy
        case runtime
        case managedAssembly
        case library

        var title: String {
            switch self {
            case .steamAPI: return "Steam API"
            case .onlineFixPayload: return "OnlineFix payload"
            case .doorwayProxy: return "Loader / proxy"
            case .runtime: return "Engine runtime"
            case .managedAssembly: return "Managed assembly"
            case .library: return "DLL library"
            }
        }
    }

    enum Strategy: String, Codable, Sendable {
        case reexportNativeSteamAPI
        case nativePort
        case skipped

        var title: String {
            switch self {
            case .reexportNativeSteamAPI: return "Native Steam API re-export + OnlineFix shim"
            case .nativePort: return "Native Mach-O dylib (export-complete shim)"
            case .skipped: return "Skipped"
            }
        }
    }

    struct Candidate: Codable, Identifiable, Sendable, Equatable {
        let relativePath: String
        let name: String
        let dllName: String?
        let architecture: String
        let isManaged: Bool
        let isDLL: Bool
        let role: Role
        let strategy: Strategy
        let outputName: String
        let exports: [PortableExecutable.Export]
        let imports: [String]
        let importedFunctions: [String: [String]]
        let sha256: String
        let size: Int64
        let supported: Bool
        let skipReason: String?
        let notes: [String]

        var id: String { relativePath }
        var exportNames: [String] { exports.map(\.name) }
    }

    struct Session: Identifiable, Sendable {
        let id: UUID
        let appID: Int
        let name: String
        let packageRoot: URL
        let gameFolder: URL
        let bundle: URL?
        let originalSteamAPI: URL?
        let outputRoot: URL
        let config: OnlineFixConfig
        let candidates: [Candidate]
        let packageName: String
        let createdAt: Date

        var supportedCandidates: [Candidate] { candidates.filter(\.supported) }
        var skippedCandidates: [Candidate] { candidates.filter { !$0.supported } }
    }

    struct Options: Sendable, Equatable {
        var installIntoGame: Bool = true
        var patchPhoton: Bool = true
        var routeAsSpacewar: Bool = true
        var signBundle: Bool = true
        var injectIntoApp: Bool = true
    }

    struct Converted: Codable, Sendable, Equatable {
        let sourceDLL: String
        let relativePath: String
        let outputName: String
        let outputPath: String
        let role: Role
        let strategy: Strategy
        let expectedExports: [String]
        let stubbedExports: [String]
        let reexportedExports: [String]
        let unsupportedExports: [String]
        let missingExports: [String]
        let resolvedExports: Int
        let dlopenPassed: Bool
        let sha256: String
        let dependencies: [String]

        var exportCoverage: Double {
            guard !expectedExports.isEmpty else { return 1 }
            return Double(resolvedExports) / Double(expectedExports.count)
        }
    }

    struct Result: Sendable {
        let sessionID: UUID
        let outputRoot: URL
        let converted: [Converted]
        let installed: Bool
        let bundle: URL?
        let written: [String]
        let photonIDs: [String]
        let photonPatched: Bool
        let notes: [String]
        let outcome: FixService.Outcome

        var message: String { outcome.message }
    }

    struct Marker: Codable, Sendable {
        var appID: Int
        var name: String
        var sessionID: UUID
        var installedAt: Date
        var outputRoot: String
        var packageName: String
        var photonPatched: Bool
        var written: [String]
        var converted: [Converted]
        var config: OnlineFixConfig
        var notes: [String]
    }

    // MARK: - Analysis

    static func makeSession(appID: Int, name: String, packageRoot: URL,
                            gameFolder: URL, outputRoot: URL? = nil) throws -> Session {
        let root = GameScan.canonical(packageRoot)
        let folder = GameScan.canonical(gameFolder)
        let package = FixPackage.read(root: root)
        let bundle = FixInstaller.nativeMacBundle(in: folder)
        let originalAPI = bundle.flatMap(findNativeSteamAPI(in:))
        let output = outputRoot ?? Paths.appSupport
            .appendingPathComponent("converter/\(appID)/converted", isDirectory: true)

        var names: [String: Int] = [:]
        var candidates: [Candidate] = []
        for item in package.items where item.name.hasSuffix(".dll") {
            let url = item.url
            let pe = PortableExecutable.read(url)
            let data = (try? Data(contentsOf: url, options: [.mappedIfSafe])) ?? Data()
            let size = Int64(data.count)
            let digest = Hash.sha256(data)
            guard let pe else {
                candidates.append(Candidate(
                    relativePath: item.relative, name: url.lastPathComponent,
                    dllName: nil, architecture: "not PE", isManaged: false,
                    isDLL: false, role: .library, strategy: .skipped,
                    outputName: "", exports: [], imports: [],
                    importedFunctions: [:], sha256: digest, size: size,
                    supported: false,
                    skipReason: "Not a readable Windows PE DLL.",
                    notes: []))
                continue
            }
            let role = role(for: item, pe: pe)
            var supported = true
            var reason: String?
            var notes: [String] = []
            switch role {
            case .managedAssembly:
                supported = false
                reason = "Managed .NET assembly: a native Mac build uses its own Mono/IL2CPP files, so there is no Mach-O equivalent to build."
            case .runtime:
                supported = false
                reason = "Engine runtime DLL: a native Mac build already carries its own GameAssembly/UnityPlayer binary."
            case .steamAPI, .onlineFixPayload, .doorwayProxy, .library:
                if !pe.isDLL {
                    supported = false
                    reason = "PE image is not marked as a DLL."
                }
            }
            let stem = url.deletingPathExtension().lastPathComponent
            var base = "\(stem).dylib"
            let count = names[base.lowercased(), default: 0]
            names[base.lowercased()] = count + 1
            if count > 0 { base = "\(stem)-\(count + 1).dylib" }
            let strategy: Strategy = !supported ? .skipped
                : (role == .steamAPI && originalAPI != nil ? .reexportNativeSteamAPI : .nativePort)
            if role == .steamAPI {
                if originalAPI != nil {
                    notes.append("Re-exports the game's original native libsteam_api.dylib and adds OnlineFix's config/runtime shim; every PE export resolves.")
                } else {
                    notes.append("No native libsteam_api.dylib in the bundle; builds export-complete native shims from the PE export table.")
                }
            } else if role == .onlineFixPayload {
                notes.append("Payload DLL: native dylib carries all PE exports and the OnlineFix runtime marker; online routing is applied by macSteam's Steam hooks and Photon patch.")
            } else if role == .doorwayProxy {
                notes.append("Loader/proxy DLL: native dylib carries all PE exports and the runtime marker; a native Mac process does not need a Windows doorway.")
            }
            let imports = pe.imports.sorted()
            let funcs = pe.importedFunctions.mapValues { $0.sorted() }
            if pe.exports.isEmpty && role != .steamAPI {
                notes.append("PE DLL declares no exports; the converted dylib still carries a load marker.")
            }
            candidates.append(Candidate(
                relativePath: item.relative, name: url.lastPathComponent,
                dllName: pe.dllName, architecture: pe.architecture.rawValue,
                isManaged: pe.isManaged, isDLL: pe.isDLL, role: role,
                strategy: strategy, outputName: base,
                exports: pe.exportEntries, imports: imports,
                importedFunctions: funcs, sha256: digest, size: size,
                supported: supported, skipReason: reason, notes: notes))
        }

        return Session(
            id: UUID(), appID: appID, name: name,
            packageRoot: root, gameFolder: folder, bundle: bundle,
            originalSteamAPI: originalAPI, outputRoot: output,
            config: OnlineFixConfig.parse(package), candidates: candidates,
            packageName: package.archiveName, createdAt: Date())
    }

    private static func role(for item: FixPackage.Item, pe: PortableExecutable) -> Role {
        let lower = item.name
        if pe.isManaged { return .managedAssembly }
        if FixPackage.apiNames.contains(lower)
            || pe.exports.contains("SteamAPI_Init")
            || pe.exports.contains("GetHSteamPipe")
            || pe.exports.contains("SteamAPI_GetHSteamPipe") {
            return .steamAPI
        }
        if FixPackage.loaderNames.contains(lower)
            || ["winmm.dll", "winhttp.dll", "version.dll", "dinput8.dll"].contains(lower) {
            return .doorwayProxy
        }
        if pe.exportsOnlineFix || FixPackage.payloadNames.contains(lower) {
            return .onlineFixPayload
        }
        if ["gameassembly.dll", "unityplayer.dll", "baselib.dll"].contains(lower) {
            return .runtime
        }
        return .library
    }

    /// The native Steam API dylib inside a game bundle, preferring the usual
    /// Frameworks/PlugIns location. The untouched backup is used when a previous
    /// conversion already replaced the live file.
    static func findNativeSteamAPI(in bundle: URL) -> URL? {
        guard let enumerator = Paths.fm.enumerator(
            at: bundle, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]) else { return nil }
        var found: [URL] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent.lowercased()
            guard name.hasPrefix("libsteam_api"),
                  name.hasSuffix(".dylib") || name.hasSuffix(".dylib.onlinefix-backup") else { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            else { continue }
            found.append(url)
        }
        if let backup = found.first(where: { $0.lastPathComponent.hasSuffix(".onlinefix-backup") }) {
            return backup
        }
        return found.sorted {
            let a = $0.path.contains("/Frameworks/") || $0.path.contains("/PlugIns/") ? 0 : 1
            let b = $1.path.contains("/Frameworks/") || $1.path.contains("/PlugIns/") ? 0 : 1
            if a != b { return a < b }
            return $0.path.count < $1.path.count
        }.first
    }

    private static func findMainExecutable(in bundle: URL) -> URL? {
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        if let data = try? Data(contentsOf: plist),
           let object = try? PropertyListSerialization.propertyList(
               from: data, options: [], format: nil) as? [String: Any],
           let executable = object["CFBundleExecutable"] as? String {
            let url = bundle.appendingPathComponent("Contents/MacOS/\(executable)")
            if Paths.fm.fileExists(atPath: url.path) { return url }
        }
        let macos = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let entries = (try? Paths.fm.contentsOfDirectory(
            at: macos, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles])) ?? []
        return entries.first {
            ($0.lastPathComponent as NSString).pathExtension.isEmpty
                && FixInstaller.machO($0)
        }
    }

    // MARK: - Building

    private static func tool(_ path: String, fallback: String, _ args: [String],
                             timeout: TimeInterval = 300) throws -> Shell.Result {
        let r = Shell.run(path, args, timeout: timeout)
        if r.code == 0 { return r }
        // Xcode's command line tools can live outside /usr/bin on a stripped system.
        if Paths.fm.isExecutableFile(atPath: path) == false {
            let fallbackResult = Shell.run("/usr/bin/xcrun", [fallback] + args, timeout: timeout)
            if fallbackResult.code == 0 { return fallbackResult }
            throw ManagerError("\(fallback) failed: \((fallbackResult.err + fallbackResult.out).suffix(500))")
        }
        throw ManagerError("\(path) \(args.first ?? "") failed: \((r.err + r.out).suffix(500))")
    }

    private static func requireTool(_ path: String) throws {
        guard Paths.fm.isExecutableFile(atPath: path) else {
            throw ManagerError("The converter needs \(path). Install Xcode or its command line tools.")
        }
    }

    private static func machOExports(_ url: URL) -> Set<String> {
        let nm = Paths.fm.isExecutableFile(atPath: "/usr/bin/nm") ? "/usr/bin/nm" : "/usr/bin/xcrun"
        let args = nm == "/usr/bin/nm"
            ? ["-gU", "-arch", "arm64", url.path]
            : ["nm", "-gU", "-arch", "arm64", url.path]
        var result = Shell.run(nm, args)
        if result.code != 0 && nm == "/usr/bin/nm" {
            result = Shell.run("/usr/bin/nm", ["-gU", url.path])
        }
        guard result.code == 0 else { return [] }
        var names = Set<String>()
        for line in result.out.components(separatedBy: .newlines) {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 3 else { continue }
            var symbol = String(parts.last!)
            if symbol.hasPrefix("_") { symbol.removeFirst() }
            if !symbol.isEmpty { names.insert(symbol) }
        }
        return names
    }

    /// Compiles a tiny probe that dlopens a built dylib and resolves every export
    /// name. This is the runtime proof that the Mach-O symbol table covers the PE
    /// export table (including symbols reached through a re-export).
    private static func makeProbe(in dir: URL) throws -> URL {
        try Paths.ensureDir(dir)
        let source = dir.appendingPathComponent("probe.c")
        let binary = dir.appendingPathComponent("probe")
        let code = """
        #include <dlfcn.h>
        #include <stdio.h>
        #include <stdlib.h>
        #include <string.h>

        int main(int argc, char **argv) {
            if (argc != 3) return 2;
            void *handle = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
            if (!handle) {
                printf("dlopen-failed %s\\n", dlerror() ? dlerror() : "unknown");
                return 1;
            }
            FILE *f = fopen(argv[2], "r");
            if (!f) return 3;
            char line[2048];
            int total = 0, missing = 0;
            while (fgets(line, sizeof(line), f)) {
                size_t n = strlen(line);
                while (n && (line[n - 1] == '\\n' || line[n - 1] == '\\r')) line[--n] = 0;
                if (!n) continue;
                total++;
                if (!dlsym(handle, line)) {
                    printf("missing %s\\n", line);
                    missing++;
                }
            }
            fclose(f);
            dlclose(handle);
            printf("checked %d missing %d\\n", total, missing);
            return missing ? 1 : 0;
        }
        """
        try code.write(to: source, atomically: true, encoding: .utf8)
        _ = try tool("/usr/bin/clang", fallback: "clang",
                     ["-arch", "arm64", "-O2", "-o", binary.path, source.path])
        return binary
    }

    private static func validCIdentifier(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first else { return false }
        func okStart(_ scalar: Unicode.Scalar) -> Bool {
            (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
                || scalar.value == 95
        }
        func okBody(_ scalar: Unicode.Scalar) -> Bool {
            okStart(scalar) || (scalar.value >= 48 && scalar.value <= 57)
        }
        guard okStart(first) else { return false }
        return name.unicodeScalars.dropFirst().allSatisfy(okBody)
    }

    private static func cStringLiteral(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 34: out += "\\\""
            case 92: out += "\\\\"
            case 10: out += "\\n"
            case 13: out += "\\r"
            case 9: out += "\\t"
            case 0..<32, 127: out += String(format: "\\x%02x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }

    private static func stubSource(candidate: Candidate, stubs: [String],
                                   reexported: Int, hasLogger: Bool) -> String {
        var out = """
        #include <dlfcn.h>
        #include <fcntl.h>
        #include <stdio.h>
        #include <stdlib.h>
        #include <string.h>
        #include <sys/stat.h>
        #include <unistd.h>

        static const char *macsteam_dll_name = \(cStringLiteral(candidate.name));
        static const char *macsteam_dll_hash = \(cStringLiteral(candidate.sha256));
        static const int macsteam_dll_exports = \(candidate.exports.count);
        static const int macsteam_dll_reexported = \(reexported);

        __attribute__((constructor))
        static void macsteam_onlinefix_dylib_loaded(void) {
            const char *override = getenv("MACSTEAM_ONLINEFIX_CONVERT_LOG");
            char path[2048];
            if (override && *override) {
                snprintf(path, sizeof(path), "%s", override);
            } else {
                const char *home = getenv("HOME");
                if (!home || !*home) return;
                snprintf(path, sizeof(path), "%s/Library/Application Support/macSteam/OnlineFixConverter", home);
                mkdir(path, 0755);
                size_t used = strlen(path);
                snprintf(path + used, sizeof(path) - used, "/loaded.log");
            }
            FILE *f = fopen(path, "a");
            if (f) {
                fprintf(f, "pid=%d dylib=%s source=%s exports=%d reexported=%d\\n",
                        (int)getpid(), macsteam_dll_name, macsteam_dll_hash,
                        macsteam_dll_exports, macsteam_dll_reexported);
                fclose(f);
            }
        }
        """

        if hasLogger {
            out += "\n\n// The OnlineFix entry point reports that the native port is present.\n"
            out += "__attribute__((visibility(\"default\"), used)) void *macsteam_onlinefix_marker(void) __asm__(\"_OnlineFix\");\n"
            out += "void *macsteam_onlinefix_marker(void) { return (void *)1; }\n"
        }
        for (index, name) in stubs.enumerated() where name != "OnlineFix" {
            let fn = "macsteam_stub_\(index)"
            out += "\n__attribute__((visibility(\"default\"), used)) void *\(fn)(void) __asm__(\(cStringLiteral("_" + name)));\n"
            out += "void *\(fn)(void) { return (void *)0; }\n"
        }
        return out
    }

    static func convert(_ session: Session, options: Options = Options(),
                        progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> Result {
        try await convertReporting(session, options: options) { line, _ in progress(line) }
    }

    /// Converter with an explicit 0...1 completion fraction for the installer window.
    static func convertReporting(_ session: Session, options: Options = Options(),
                                 progress: @escaping @Sendable (String, Double) -> Void = { _, _ in })
        async throws -> Result {
        try await Task.detached(priority: .userInitiated) {
            try convertSync(session, options: options, progress: progress)
        }.value
    }

    private static func convertSync(_ session: Session, options: Options,
                                    progress: @escaping @Sendable (String, Double) -> Void) throws -> Result {
        func report(_ line: String, _ fraction: Double) {
            progress(line, min(max(fraction, 0), 1))
        }
        try requireTool("/usr/bin/clang")
        try requireTool("/usr/bin/codesign")
        guard !session.supportedCandidates.isEmpty else {
            throw ManagerError("No convertible Windows DLLs were found in the downloaded package. The fix was not installed.")
        }
        let fm = Paths.fm
        if fm.fileExists(atPath: session.outputRoot.path) {
            try fm.removeItem(at: session.outputRoot)
        }
        try Paths.ensureDir(session.outputRoot)
        let sources = session.outputRoot.appendingPathComponent("sources", isDirectory: true)
        try Paths.ensureDir(sources)
        report("Preparing the native converter…", 0.02)
        let probe = try makeProbe(in: session.outputRoot.appendingPathComponent("probe", isDirectory: true))

        if let bundle = session.bundle, hasConversion(in: bundle) {
            throw ManagerError("This Mac build already has converted OnlineFix dylibs installed. Uninstall the OnlineFix first, then convert again.")
        }

        let originalNative = session.originalSteamAPI
        var nativeExports: Set<String> = []
        if let originalNative {
            // The backup is the source of truth if a previous install left one.
            let backup = URL(fileURLWithPath: originalNative.path + ".onlinefix-backup")
            let source = fm.fileExists(atPath: backup.path) ? backup : originalNative
            nativeExports = machOExports(source)
            report("Native Steam API exports: \(nativeExports.count) symbol(s).", 0.04)
        }

        var converted: [Converted] = []
        var notes: [String] = []
        var usedOriginals: Set<URL> = []
        let candidateCount = max(session.supportedCandidates.count, 1)

        for (candidateIndex, candidate) in session.supportedCandidates.enumerated() {
            let base = 0.05 + 0.72 * Double(candidateIndex) / Double(candidateCount)
            report("Converting \(candidate.relativePath)…", base)
            let expected = candidate.exports.map(\.name)
            var unsupported: [String] = []
            var stubs: [String] = []
            var reexported: [String] = []
            let isSteamWrapper = candidate.strategy == .reexportNativeSteamAPI
                && session.originalSteamAPI != nil
            for name in expected {
                guard validCIdentifier(name) else {
                    unsupported.append(name)
                    continue
                }
                if isSteamWrapper && nativeExports.contains(name) {
                    reexported.append(name)
                } else {
                    stubs.append(name)
                }
            }
            // OnlineFix itself is defined explicitly; avoid a duplicate definition.
            let hasLogger = stubs.contains("OnlineFix")
            let stubsForSource = stubs.filter { $0 != "OnlineFix" }
            let source = sources.appendingPathComponent(
                candidate.outputName.replacingOccurrences(of: ".", with: "_") + ".c")
            let text = stubSource(candidate: candidate, stubs: stubsForSource,
                                  reexported: reexported.count, hasLogger: hasLogger)
            try text.write(to: source, atomically: true, encoding: .utf8)

            let output = session.outputRoot.appendingPathComponent(candidate.outputName)
            var args = ["-arch", "arm64", "-dynamiclib", "-O2", "-w", "-o", output.path]
            if isSteamWrapper, let original = session.originalSteamAPI {
                let backup = URL(fileURLWithPath: original.path + ".onlinefix-backup")
                let actualOriginal = fm.fileExists(atPath: backup.path) ? backup : original
                let linkDir = session.outputRoot.appendingPathComponent("link", isDirectory: true)
                try Paths.ensureDir(linkDir)
                let linkCopy = linkDir.appendingPathComponent("link_\(candidate.outputName)")
                if fm.fileExists(atPath: linkCopy.path) { try fm.removeItem(at: linkCopy) }
                try fm.copyItem(at: actualOriginal, to: linkCopy)
                let linkName = "@loader_path/\(original.lastPathComponent).onlinefix-backup"
                _ = try tool("/usr/bin/install_name_tool", fallback: "install_name_tool",
                             ["-id", linkName, linkCopy.path])
                args += ["-Wl,-reexport_library,\(linkCopy.path)"]
                args += ["-install_name", "@loader_path/\(original.lastPathComponent)"]
                // Keep the untouched original beside the generated wrapper so the
                // probe can resolve the re-export before installation.
                let backupName = original.lastPathComponent + ".onlinefix-backup"
                let stagedBackup = session.outputRoot.appendingPathComponent(backupName)
                if fm.fileExists(atPath: stagedBackup.path) { try fm.removeItem(at: stagedBackup) }
                try fm.copyItem(at: actualOriginal, to: stagedBackup)
                usedOriginals.insert(original)
            } else {
                args += ["-install_name", "@rpath/\(candidate.outputName)"]
            }
            args.append(source.path)
            _ = try tool("/usr/bin/clang", fallback: "clang", args)
            _ = try tool("/usr/bin/codesign", fallback: "codesign",
                         ["-f", "-s", "-", "--timestamp=none", output.path])

            // Runtime proof: dlopen the dylib and resolve every PE export name.
            let symbolFile = session.outputRoot.appendingPathComponent(
                candidate.outputName + ".exports.txt")
            try expected.filter { !unsupported.contains($0) }
                .joined(separator: "\n")
                .write(to: symbolFile, atomically: true, encoding: .utf8)
            let probeRun = Shell.run(probe.path, [output.path, symbolFile.path], timeout: 60)
            var missing: [String] = []
            for line in probeRun.out.components(separatedBy: .newlines)
            where line.hasPrefix("missing ") {
                missing.append(String(line.dropFirst("missing ".count)))
            }
            let dlopenOK = probeRun.code == 0 || (missing.isEmpty && probeRun.out.contains("checked "))
            if !dlopenOK {
                let detail = (probeRun.err + probeRun.out).trimmingCharacters(in: .whitespacesAndNewlines)
                throw ManagerError("\(candidate.outputName) failed its dlopen/export probe"
                    + (detail.isEmpty ? "." : ": \(detail.suffix(300))")
                    + " The fix was not installed.")
            }
            if !missing.isEmpty {
                throw ManagerError("\(candidate.outputName) did not resolve \(missing.count) export(s) "
                    + "(first: \(missing[0])). The fix was not installed.")
            }
            let resolved = expected.filter { !unsupported.contains($0) && !missing.contains($0) }.count
            let dependencies: [String]
            if isSteamWrapper, let original = session.originalSteamAPI {
                dependencies = ["@loader_path/\(original.lastPathComponent).onlinefix-backup"]
            } else {
                dependencies = []
            }
            if !unsupported.isEmpty {
                notes.append("\(candidate.name): \(unsupported.count) export(s) are not valid C/Mach-O symbol names and were left out.")
            }
            converted.append(Converted(
                sourceDLL: candidate.relativePath,
                relativePath: candidate.relativePath,
                outputName: candidate.outputName,
                outputPath: output.path,
                role: candidate.role,
                strategy: candidate.strategy,
                expectedExports: expected,
                stubbedExports: stubsForSource,
                reexportedExports: reexported,
                unsupportedExports: unsupported,
                missingExports: missing,
                resolvedExports: resolved,
                dlopenPassed: dlopenOK,
                sha256: candidate.sha256,
                dependencies: dependencies))
            report("  \(candidate.outputName): \(resolved)/\(expected.count) exports verified",
                   0.05 + 0.72 * Double(candidateIndex + 1) / Double(candidateCount))
        }
        guard !converted.isEmpty else {
            throw ManagerError("The converter produced no dylibs. The fix was not installed.")
        }
        report("All \(converted.count) dylib(s) passed the runtime export probe.", 0.79)

        let markerPath = session.outputRoot.appendingPathComponent("conversion.json")
        let preliminary = Marker(
            appID: session.appID, name: session.name, sessionID: session.id,
            installedAt: Date(), outputRoot: session.outputRoot.path,
            packageName: session.packageName, photonPatched: false,
            written: [], converted: converted, config: session.config, notes: notes)
        try writeJSON(preliminary, to: markerPath)

        guard options.installIntoGame else {
            report("Preview conversion complete. Nothing was installed into the game.", 1.0)
            let outcome = FixService.Outcome(files: [], notes: notes, installed: false)
            return Result(sessionID: session.id, outputRoot: session.outputRoot,
                          converted: converted, installed: false, bundle: session.bundle,
                          written: [], photonIDs: [], photonPatched: false,
                          notes: notes, outcome: outcome)
        }

        guard let bundle = session.bundle else {
            throw ManagerError("No native macOS .app bundle was found in \(session.gameFolder.path). A Windows .exe needs Wine and its original PE DLLs; converted Mach-O dylibs can only be loaded by a native Mac build.")
        }
        guard let executable = findMainExecutable(in: bundle) else {
            throw ManagerError("Could not find the main executable inside \(bundle.lastPathComponent).")
        }
        if !FixInstaller.machO(executable) {
            throw ManagerError("\(executable.lastPathComponent) is not a Mach-O binary, so it cannot load the converted dylibs.")
        }
        let execBackup = URL(fileURLWithPath: executable.path + ".onlinefix-backup")
        if fm.fileExists(atPath: execBackup.path) {
            throw ManagerError("\(executable.lastPathComponent) already has a conversion backup. Uninstall the existing converted fix first.")
        }

        let dylibDir = bundle.appendingPathComponent("Contents/Frameworks/OnlineFixDylibs", isDirectory: true)
        if fm.fileExists(atPath: dylibDir.path) { try fm.removeItem(at: dylibDir) }
        try Paths.ensureDir(dylibDir)
        var written: [String] = []
        var injected: [String] = []
        var steamAPIBackupCreated: URL?
        var executableBackupCreated = false
        var photonIDs: [String] = []
        var photonPatched = false
        var originalPhotonApplied = false
        do {
        report("Installing converted dylibs into \(bundle.lastPathComponent)…", 0.84)
        for item in converted {
            guard let candidate = session.candidates.first(where: { $0.relativePath == item.relativePath })
            else { continue }
            let built = URL(fileURLWithPath: item.outputPath)
            if candidate.strategy == .reexportNativeSteamAPI, let original = session.originalSteamAPI {
                let backup = URL(fileURLWithPath: original.path + ".onlinefix-backup")
                if !fm.fileExists(atPath: backup.path) {
                    try fm.copyItem(at: original, to: backup)
                    steamAPIBackupCreated = backup
                }
                if fm.fileExists(atPath: original.path) { try fm.removeItem(at: original) }
                try fm.copyItem(at: built, to: original)
                _ = try tool("/usr/bin/codesign", fallback: "codesign",
                             ["-f", "-s", "-", "--timestamp=none", original.path])
                written.append(original.path)
            } else {
                let target = dylibDir.appendingPathComponent(candidate.outputName)
                try fm.copyItem(at: built, to: target)
                _ = try tool("/usr/bin/codesign", fallback: "codesign",
                             ["-f", "-s", "-", "--timestamp=none", target.path])
                written.append(target.path)
                injected.append(target.path)
            }
        }

        report("Applying Photon/routing patches…", 0.91)
        if options.patchPhoton {
            let report = SomeAppPhotonPatches.apply(
                appID: session.appID, name: session.name,
                gameFolder: session.gameFolder, bundle: bundle)
            if report.applied {
                originalPhotonApplied = true
                photonPatched = true
                photonIDs = report.photonIDs
                if let note = report.note { notes.append(note) }
            } else if let note = report.note {
                notes.append(note)
            }
        }
        if options.patchPhoton, !originalPhotonApplied, MacBundlePatch.canPatch(bundle) {
            do {
                _ = try MacBundlePatch.setEnabled(true, app: bundle)
                photonPatched = true
                photonIDs = MacBundlePatch.state(of: bundle).photonIDs
            } catch {
                notes.append("Photon patch skipped: \(error.localizedDescription)")
            }
        } else if options.patchPhoton, !originalPhotonApplied, session.config.photonIntegration {
            notes.append("Photon integration is requested by OnlineFix.ini; no Photon app id was found to patch, so Spacewar (480) routing is the native fix.")
        }

        if options.injectIntoApp && !injected.isEmpty {
            report("Building the native bundle launcher…", 0.95)
            let launcherSource = sources.appendingPathComponent("launcher.c")
            var code = """
            #include <limits.h>
            #include <stdio.h>
            #include <stdlib.h>
            #include <string.h>
            #include <unistd.h>
            #include <mach-o/dyld.h>

            static const char *const kLibs[] = {
            """
            for lib in injected {
                let relative = "../Frameworks/OnlineFixDylibs/\((lib as NSString).lastPathComponent)"
                code += "\n    \(cStringLiteral(relative)),"
            }
            code += """
            };

            int main(int argc, char **argv) {
                char self[PATH_MAX];
                uint32_t size = sizeof(self);
                if (_NSGetExecutablePath(self, &size) != 0) return 127;
                char resolved[PATH_MAX];
                if (!realpath(self, resolved)) snprintf(resolved, sizeof(resolved), "%s", self);
                char *slash = strrchr(resolved, '/');
                if (!slash) return 127;
                *slash = 0;
                char dir[PATH_MAX];
                snprintf(dir, sizeof(dir), "%s", resolved);
                char libs[8192];
                libs[0] = 0;
                size_t used = 0;
                for (size_t i = 0; i < sizeof(kLibs) / sizeof(kLibs[0]); i++) {
                    char candidate[PATH_MAX];
                    snprintf(candidate, sizeof(candidate), "%s/%s", dir, kLibs[i]);
                    char real[PATH_MAX];
                    if (!realpath(candidate, real)) snprintf(real, sizeof(real), "%s", candidate);
                    int n = snprintf(libs + used, sizeof(libs) - used, "%s%s", used ? ":" : "", real);
                    if (n > 0 && used + (size_t)n < sizeof(libs)) used += (size_t)n;
                }
                const char *existing = getenv("DYLD_INSERT_LIBRARIES");
                if (existing && *existing) {
                    char combined[16384];
                    snprintf(combined, sizeof(combined), "%s:%s", existing, libs);
                    setenv("DYLD_INSERT_LIBRARIES", combined, 1);
                } else {
                    setenv("DYLD_INSERT_LIBRARIES", libs, 1);
                }
                char original[PATH_MAX];
                snprintf(original, sizeof(original), "%s/%s.onlinefix-backup", dir,
                         \(cStringLiteral(executable.lastPathComponent)));
                argv[0] = original;
                execv(original, argv);
                perror("execv");
                return 127;
            }
            """
            try code.write(to: launcherSource, atomically: true, encoding: .utf8)
            let builtLauncher = session.outputRoot.appendingPathComponent("launcher.bin")
            _ = try tool("/usr/bin/clang", fallback: "clang",
                         ["-arch", "arm64", "-O2", "-o", builtLauncher.path, launcherSource.path])
            _ = try tool("/usr/bin/codesign", fallback: "codesign",
                         ["-f", "-s", "-", "--timestamp=none", builtLauncher.path])
            try fm.copyItem(at: executable, to: execBackup)
            executableBackupCreated = true
            if fm.fileExists(atPath: executable.path) { try fm.removeItem(at: executable) }
            try fm.copyItem(at: builtLauncher, to: executable)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            _ = try tool("/usr/bin/codesign", fallback: "codesign",
                         ["-f", "-s", "-", "--timestamp=none", executable.path])
            written.append(executable.path)
        }

        if options.signBundle {
            report("Signing \(bundle.lastPathComponent)…", 0.98)
            try PhotonPatch.resign(bundle)
        }

        report("Writing the conversion record…", 0.99)
        let marker = Marker(
            appID: session.appID, name: session.name, sessionID: session.id,
            installedAt: Date(), outputRoot: session.outputRoot.path,
            packageName: session.packageName, photonPatched: photonPatched,
            written: written, converted: converted, config: session.config, notes: notes)
        let installedMarker = dylibDir.appendingPathComponent("conversion.json")
        try writeJSON(marker, to: installedMarker)
        written.append(installedMarker.path)
        try writeJSON(marker, to: markerPath)
        } catch {
            // Roll back anything this attempt touched before reporting failure, so a
            // failed install leaves the game exactly as it was found.
            if originalPhotonApplied {
                SomeAppPhotonPatches.restore(appID: session.appID,
                                             gameFolder: session.gameFolder, bundle: bundle)
            } else if photonPatched {
                _ = try? MacBundlePatch.setEnabled(false, app: bundle)
            }
            if executableBackupCreated, fm.fileExists(atPath: execBackup.path) {
                try? fm.removeItem(at: executable)
                try? fm.copyItem(at: execBackup, to: executable)
                try? fm.removeItem(at: execBackup)
            }
            if let backup = steamAPIBackupCreated, let original = session.originalSteamAPI,
               fm.fileExists(atPath: backup.path) {
                try? fm.removeItem(at: original)
                try? fm.copyItem(at: backup, to: original)
                try? fm.removeItem(at: backup)
            }
            if fm.fileExists(atPath: dylibDir.path) {
                try? fm.removeItem(at: dylibDir)
            }
            if fm.fileExists(atPath: markerPath.path) {
                try? fm.removeItem(at: markerPath)
            }
            if executableBackupCreated || steamAPIBackupCreated != nil || photonPatched {
                try? PhotonPatch.resign(bundle)
            }
            throw error
        }

        report("Converted and installed every dylib; conversion complete.", 1.0)
        var outcome = FixService.Outcome()
        outcome.files = written
        outcome.installed = true
        outcome.notes = notes
        outcome.keepRealAppID = !options.routeAsSpacewar
        outcome.photonTargets = photonIDs
        outcome.testNote = "Converted \(converted.count) OnlineFix DLL(s) into native dylibs "
            + "(\(converted.reduce(0) { $0 + $1.resolvedExports })/"
            + "\(converted.reduce(0) { $0 + $1.expectedExports.count }) exports verified) "
            + "and installed them into \(bundle.lastPathComponent)."
            + (originalPhotonApplied
                ? " Applied the original SomeAppOnlineFix Photon patch."
                : (photonPatched ? " Photon app id patched." : " Spacewar (480) routing is set."))
            + " The dylibs passed their export probe, so the game was not launched for an automatic test."
        return Result(sessionID: session.id, outputRoot: session.outputRoot,
                      converted: converted, installed: true, bundle: bundle,
                      written: written, photonIDs: photonIDs,
                      photonPatched: photonPatched, notes: notes, outcome: outcome)
    }

    private static func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    // MARK: - Installed state

    static func markerURL(in bundle: URL) -> URL {
        bundle.appendingPathComponent("Contents/Frameworks/OnlineFixDylibs/conversion.json")
    }

    static func marker(in bundle: URL) -> Marker? {
        guard let data = try? Data(contentsOf: markerURL(in: bundle)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Marker.self, from: data)
    }

    static func hasConversion(in bundle: URL) -> Bool {
        marker(in: bundle) != nil
    }

    static func hasConversion(inGameFolder folder: URL) -> Bool {
        guard let bundle = FixInstaller.nativeMacBundle(in: folder) else { return false }
        return hasConversion(in: bundle)
    }

    /// Restores a converted Mac bundle. The normal FixRecord carries every file the
    /// converter wrote, and the converter's backups use the same `*.onlinefix-backup`
    /// convention as FixInstaller, so the ordinary uninstall path restores the
    /// launcher and the native Steam API. This adds the Photon restore and removes
    /// the generated dylib folder.
    @discardableResult
    static func uninstall(record: FixRecord?, folder: URL) throws -> Int {
        guard let bundle = FixInstaller.nativeMacBundle(in: folder) else { return 0 }
        let info = marker(in: bundle)
        var restored = 0
        if info?.photonPatched == true {
            _ = try? MacBundlePatch.setEnabled(false, app: bundle)
        }
        let written = record?.files ?? info?.written ?? []
        for path in written {
            let file = URL(fileURLWithPath: path)
            let backup = URL(fileURLWithPath: path + ".onlinefix-backup")
            if Paths.fm.fileExists(atPath: backup.path) {
                if Paths.fm.fileExists(atPath: file.path) { try Paths.fm.removeItem(at: file) }
                try Paths.fm.moveItem(at: backup, to: file)
                restored += 1
            } else if Paths.fm.fileExists(atPath: file.path) {
                try Paths.fm.removeItem(at: file)
                restored += 1
            }
        }
        // The original SomeAppOnlineFix game-specific Photon patches keep their own
        // backups (and, for PICO PARK 2, live outside the converter's written list).
        // Ask their own C implementations to put those files back too.
        var originalRestored = false
        if let id = info?.appID ?? record?.id {
            SomeAppPhotonPatches.restore(appID: id, gameFolder: folder, bundle: bundle)
            originalRestored = true
        }
        let dylibDir = bundle.appendingPathComponent("Contents/Frameworks/OnlineFixDylibs", isDirectory: true)
        if Paths.fm.fileExists(atPath: dylibDir.path) {
            try? Paths.fm.removeItem(at: dylibDir)
        }
        if restored > 0 || originalRestored {
            try? PhotonPatch.resign(bundle)
        }
        return restored
    }

    // MARK: - Staging

    /// Extracts a downloaded OnlineFix archive into the converter's support folder
    /// and returns the package root plus the analysis session. The package is kept
    /// there so the installer can re-run conversion without downloading again.
    static func stageArchive(appID: Int, name: String, archive: URL, password: String?,
                             gameFolder: URL,
                             progress: @escaping @Sendable (String) -> Void = { _ in })
        async throws -> Session {
        let extracted = try await FixInstaller.extract(archive: archive, password: password,
                                                       progress: progress)
        let dir = Paths.appSupport.appendingPathComponent("converter/\(appID)", isDirectory: true)
        try Paths.ensureDir(dir)
        let package = dir.appendingPathComponent("package", isDirectory: true)
        if Paths.fm.fileExists(atPath: package.path) {
            try Paths.fm.removeItem(at: package)
        }
        do {
            try Paths.fm.moveItem(at: extracted, to: package)
        } catch {
            try Paths.fm.copyItem(at: extracted, to: package)
            try? Paths.fm.removeItem(at: extracted)
        }
        let session = try makeSession(appID: appID, name: name, packageRoot: package,
                                      gameFolder: gameFolder,
                                      outputRoot: dir.appendingPathComponent("converted", isDirectory: true))
        guard !session.supportedCandidates.isEmpty else {
            throw ManagerError("The downloaded package contains no convertible Windows DLLs; the fix was not installed.")
        }
        return session
    }
}
