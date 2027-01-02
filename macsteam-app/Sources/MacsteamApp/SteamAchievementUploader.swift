// Uploads a selected achievement set to a Steam profile through Steamworks.
//
// The app itself is not a game, so the upload runs in a short-lived child
// process of the same executable (`--achievement-upload`). That process loads
// Steam's own arm64 Steamworks shim, asks it to update the local user's stats
// for the target App ID, and stores the result on Steam.

import Darwin
import Foundation

struct AchievementUploadResult: Equatable, Sendable {
    let ok: Bool
    let message: String
}

private final class UploadTimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var expired = false

    func markExpired() {
        lock.lock()
        expired = true
        lock.unlock()
    }

    var isExpired: Bool {
        lock.lock()
        defer { lock.unlock() }
        return expired
    }
}

enum SteamAchievementUploader {
    static func upload(appID: Int, selectedIDs: [String], allIDs: [String]) async -> AchievementUploadResult {
        guard appID > 0 else {
            return AchievementUploadResult(ok: false, message: "Invalid App ID.")
        }
        guard !selectedIDs.isEmpty || !allIDs.isEmpty else {
            return AchievementUploadResult(ok: false, message: "No achievements were selected.")
        }
        guard let shim = findShim(appID: appID) else {
            return AchievementUploadResult(
                ok: false,
                message: "Steam's arm64 Steamworks library was not found. Start Steam and try again.")
        }
        guard let executable = Bundle.main.executableURL else {
            return AchievementUploadResult(ok: false, message: "macSteam's executable path could not be found.")
        }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = [
                    "--achievement-upload",
                    "--appid", String(appID),
                    "--shim", shim.path,
                    "--ids", selectedIDs.joined(separator: ","),
                    "--all", allIDs.joined(separator: ","),
                ]
                let output = Pipe()
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                let timedOut = UploadTimeoutFlag()
                let watchdog = DispatchWorkItem {
                    timedOut.markExpired()
                    if process.isRunning { process.terminate() }
                }
                DispatchQueue.global(qos: .utility).asyncAfter(
                    deadline: .now() + 25, execute: watchdog)
                defer { watchdog.cancel() }
                do {
                    try process.run()
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    if let answer = parse(data) {
                        continuation.resume(returning: answer)
                    } else if timedOut.isExpired {
                        continuation.resume(returning: AchievementUploadResult(
                            ok: false,
                            message: "Steam took too long to answer the achievement upload. Close any game, restart Steam, and try again."))
                    } else if !process.isRunning, process.terminationStatus != 0 {
                        continuation.resume(returning: AchievementUploadResult(
                            ok: false,
                            message: "The achievement uploader exited with code \(process.terminationStatus)."))
                    } else {
                        continuation.resume(returning: AchievementUploadResult(
                            ok: false,
                            message: "Steam did not return a readable answer from the achievement uploader."))
                    }
                } catch {
                    continuation.resume(returning: AchievementUploadResult(
                        ok: false, message: "Could not start the achievement uploader: \(error.localizedDescription)"))
                }
            }
        }
    }

    private static func parse(_ data: Data) -> AchievementUploadResult? {
        for line in data.split(separator: 0x0A).reversed() {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let ok = object["ok"] as? Bool,
                  let message = object["message"] as? String else { continue }
            return AchievementUploadResult(ok: ok, message: message)
        }
        return nil
    }

    static func findShim(appID: Int) -> URL? {
        let steamShim = Paths.innerClientMacOS.appendingPathComponent(
            "Frameworks/Steam Helper.app/Contents/MacOS/libsteam_api.dylib")
        if isArm64(steamShim) { return steamShim }

        guard let root = SteamLibrary.installDir(appID: appID) else { return nil }
        let fm = FileManager.default
        let skipped: Set<String> = ["Data", "StreamingAssets", "Resources", "Content", "logs"]
        var queue: [(URL, Int)] = [(root, 0)]
        while !queue.isEmpty {
            let (directory, depth) = queue.removeFirst()
            guard depth <= 8 else { continue }
            guard let entries = try? fm.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]) else { continue }
            for entry in entries {
                let name = entry.lastPathComponent
                if name == "libsteam_api.dylib" || name == "steam_api.dylib" {
                    if isArm64(entry) { return entry }
                    continue
                }
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir && !skipped.contains(name) {
                    queue.append((entry, depth + 1))
                }
            }
        }
        return nil
    }

    private static func isArm64(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let result = Subprocess.run("/usr/bin/lipo", ["-info", url.path])
        return result.code == 0 && result.stdout.contains("arm64")
    }
}

/// The `--achievement-upload` child process entry point. It speaks only to
/// Steamworks and writes one JSON line to stdout for the parent to read.
enum AchievementUploadSupport {
    private typealias InitFn = @convention(c) () -> Bool
    private typealias ShutdownFn = @convention(c) () -> Void
    private typealias RunCallbacksFn = @convention(c) () -> Void
    private typealias InterfaceFn = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias RequestStatsFn = @convention(c) (UnsafeMutableRawPointer?) -> Bool
    private typealias SetAchievementFn = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Bool
    private typealias ClearAchievementFn = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Bool
    private typealias StoreStatsFn = @convention(c) (UnsafeMutableRawPointer?) -> Bool
    private typealias SubscribedFn = @convention(c) (UnsafeMutableRawPointer?, UInt32) -> Bool

    struct Answer: Encodable {
        let ok: Bool
        let owned: Bool?
        let message: String
    }

    static func run(_ arguments: [String]) -> Int32 {
        func argument(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag),
                  index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }

        guard let appIDText = argument("--appid"), let appID = UInt32(appIDText),
              let shimPath = argument("--shim") else {
            return emit(Answer(ok: false, owned: nil,
                               message: "Achievement uploader arguments are incomplete."), code: 2)
        }
        let selected = split(argument("--ids") ?? "")
        let all = split(argument("--all") ?? "")
        guard !selected.isEmpty || !all.isEmpty else {
            return emit(Answer(ok: false, owned: nil, message: "No achievements were selected."), code: 1)
        }

        setenv("SteamAppId", appIDText, 1)
        setenv("SteamGameId", appIDText, 1)

        guard let library = dlopen(shimPath, RTLD_NOW | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "unknown dlopen error"
            return emit(Answer(ok: false, owned: nil,
                               message: "Could not load Steamworks: \(reason)"), code: 1)
        }
        defer { dlclose(library) }

        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let pointer = dlsym(library, name) else { return nil }
            return unsafeBitCast(pointer, to: T.self)
        }
        func firstSymbol<T>(_ names: [String], as type: T.Type) -> T? {
            for name in names {
                if let found: T = symbol(name, as: type) { return found }
            }
            return nil
        }

        let initializers = ["SteamAPI_Init", "SteamAPI_InitSafe"].compactMap {
            symbol($0, as: InitFn.self)
        }
        guard !initializers.isEmpty else {
            return emit(Answer(ok: false, owned: nil,
                               message: "The Steamworks library has no initializer."), code: 1)
        }
        let shutdown = symbol("SteamAPI_Shutdown", as: ShutdownFn.self)
        let runCallbacks = symbol("SteamAPI_RunCallbacks", as: RunCallbacksFn.self)
        let userStats = firstSymbol((1...20).reversed().map {
            String(format: "SteamAPI_SteamUserStats_v%03d", $0)
        }, as: InterfaceFn.self)
        let apps = firstSymbol((1...20).reversed().map {
            String(format: "SteamAPI_SteamApps_v%03d", $0)
        }, as: InterfaceFn.self)
        let requestStats = symbol("SteamAPI_ISteamUserStats_RequestCurrentStats", as: RequestStatsFn.self)
        let setAchievement = symbol("SteamAPI_ISteamUserStats_SetAchievement", as: SetAchievementFn.self)
        let clearAchievement = symbol("SteamAPI_ISteamUserStats_ClearAchievement", as: ClearAchievementFn.self)
        let storeStats = symbol("SteamAPI_ISteamUserStats_StoreStats", as: StoreStatsFn.self)
        let isSubscribed = symbol("SteamAPI_ISteamApps_BIsSubscribedApp", as: SubscribedFn.self)

        guard let userStats, let apps, let setAchievement, let storeStats, let isSubscribed else {
            return emit(Answer(ok: false, owned: nil,
                               message: "The Steamworks library is missing achievement functions."), code: 1)
        }
        if !all.isEmpty, clearAchievement == nil {
            return emit(Answer(ok: false, owned: nil,
                               message: "This Steamworks library cannot lock achievements."), code: 1)
        }

        var initialized = false
        for initializer in initializers {
            if initializer() { initialized = true; break }
        }
        guard initialized else {
            return emit(Answer(ok: false, owned: true,
                               message: "SteamAPI_Init failed. Start Steam, sign in as the game's owner, then try again."), code: 1)
        }
        defer { shutdown?() }

        guard let statsInterface = userStats(), let appsInterface = apps() else {
            return emit(Answer(ok: false, owned: nil,
                               message: "Steamworks did not return the stats interface."), code: 1)
        }
        guard isSubscribed(appsInterface, appID) else {
            return emit(Answer(ok: false, owned: false,
                               message: "This game is not on your Steam account, so its achievements cannot be uploaded to your profile."), code: 1)
        }

        _ = requestStats?(statsInterface)
        for _ in 0..<10 {
            runCallbacks?()
            usleep(100_000)
        }

        let selectedSet = Set(selected)
        let allSet = Set(all)
        var stored = 0
        var cleared = 0
        var clearAttempts = 0
        func set(_ id: String) -> Bool {
            id.withCString { setAchievement(statsInterface, $0) }
        }
        func clear(_ id: String) -> Bool {
            guard let clearAchievement else { return false }
            return id.withCString { clearAchievement(statsInterface, $0) }
        }

        if all.isEmpty {
            for id in selected {
                if set(id) { stored += 1 }
            }
        } else {
            for id in all {
                if selectedSet.contains(id) {
                    if set(id) { stored += 1 }
                } else if clearAchievement != nil {
                    clearAttempts += 1
                    if clear(id) { cleared += 1 }
                }
            }
            for id in selected where !allSet.contains(id) {
                if set(id) { stored += 1 }
            }
        }

        let queued = storeStats(statsInterface)
        for _ in 0..<20 {
            runCallbacks?()
            usleep(100_000)
        }
        guard queued else {
            return emit(Answer(ok: false, owned: true,
                               message: "Steam rejected the achievement update. Make sure you are signed in to the account that owns this game."), code: 1)
        }
        var message: String
        if selected.isEmpty {
            guard cleared > 0 else {
                return emit(Answer(ok: false, owned: true,
                                   message: "Steam did not clear any achievements from your profile. Try again after starting a game once or restarting Steam."), code: 1)
            }
            if cleared < clearAttempts {
                message = "Steam cleared \(cleared) of \(clearAttempts) achievements from your Steam profile."
            } else {
                message = "Cleared \(cleared) achievement\(cleared == 1 ? "" : "s") from your Steam profile."
            }
            message += " It can take a few minutes for your profile to refresh."
            return emit(Answer(ok: cleared == clearAttempts, owned: true, message: message),
                        code: cleared == clearAttempts ? 0 : 1)
        }

        guard stored > 0 else {
            return emit(Answer(ok: false, owned: true,
                               message: "Steam did not accept any of the selected achievement IDs. Make sure the game has been opened once and Steam is signed in to the owner account."), code: 1)
        }
        let allStored = stored == selected.count
        if allStored {
            message = "Uploaded \(stored) of \(selected.count) selected achievement\(selected.count == 1 ? "" : "s") to your Steam profile."
        } else {
            message = "Steam accepted \(stored) of \(selected.count) selected achievements."
        }
        if clearAttempts > 0 {
            message += " Locked \(cleared) of \(clearAttempts) unselected achievement\(clearAttempts == 1 ? "" : "s")."
        }
        message += " It can take a few minutes for your profile to refresh."
        return emit(Answer(ok: allStored, owned: true, message: message), code: allStored ? 0 : 1)
    }

    private static func split(_ text: String) -> [String] {
        text.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func emit(_ answer: Answer, code: Int32) -> Int32 {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(answer) {
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
        return code
    }
}
