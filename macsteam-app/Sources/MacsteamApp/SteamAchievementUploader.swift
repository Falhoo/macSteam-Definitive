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
                    deadline: .now() + 40, execute: watchdog)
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
    private typealias FamilySharedFn = @convention(c) (UnsafeMutableRawPointer?, UInt32) -> Bool
    private typealias NumAchievementsFn = @convention(c) (UnsafeMutableRawPointer?) -> UInt32
    private typealias GetAchievementFn = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafeMutablePointer<Bool>?) -> Bool
    private typealias ManualInitFn = @convention(c) () -> Void
    private typealias GetPipeFn = @convention(c) () -> Int32
    private typealias ManualRunFrameFn = @convention(c) (Int32) -> Void
    private typealias ManualGetNextFn = @convention(c) (Int32, UnsafeMutableRawPointer) -> Bool
    private typealias ManualFreeLastFn = @convention(c) (Int32) -> Void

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
        let isFamilyShared = symbol("SteamAPI_ISteamApps_BIsSubscribedFromFamilySharing", as: FamilySharedFn.self)
        let getNumAchievements = symbol("SteamAPI_ISteamUserStats_GetNumAchievements", as: NumAchievementsFn.self)
        let getAchievement = symbol("SteamAPI_ISteamUserStats_GetAchievement", as: GetAchievementFn.self)
        let manualInit = symbol("SteamAPI_ManualDispatch_Init", as: ManualInitFn.self)
        let getHSteamPipe = symbol("SteamAPI_GetHSteamPipe", as: GetPipeFn.self)
        let manualRunFrame = symbol("SteamAPI_ManualDispatch_RunFrame", as: ManualRunFrameFn.self)
        let manualGetNext = symbol("SteamAPI_ManualDispatch_GetNextCallback", as: ManualGetNextFn.self)
        let manualFreeLast = symbol("SteamAPI_ManualDispatch_FreeLastCallback", as: ManualFreeLastFn.self)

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
                               message: "SteamAPI_Init failed. Start Steam, sign in to an account that owns or shares this game, then try again."), code: 1)
        }
        defer { shutdown?() }

        guard let statsInterface = userStats(), let appsInterface = apps() else {
            return emit(Answer(ok: false, owned: nil,
                               message: "Steamworks did not return the stats interface."), code: 1)
        }
        let familyShared = isFamilyShared?(appsInterface, appID) ?? false
        guard isSubscribed(appsInterface, appID) || familyShared else {
            return emit(Answer(ok: false, owned: false,
                               message: "This game is not owned or shared with you through Steam Families, so its achievements cannot be uploaded to your profile."), code: 1)
        }

        _ = requestStats?(statsInterface)
        let useManualDispatch = manualInit != nil && getHSteamPipe != nil
            && manualRunFrame != nil && manualGetNext != nil && manualFreeLast != nil
        if useManualDispatch { manualInit?() }
        let hSteamPipe = getHSteamPipe?() ?? 0
        let callbackBuffer = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 8)
        defer { callbackBuffer.deallocate() }
        var lastStoreResult: Int32?
        var storeCallbackSeen = false

        func pump(_ attempts: Int) {
            for _ in 0..<attempts {
                if useManualDispatch, let manualRunFrame, let manualGetNext, let manualFreeLast {
                    manualRunFrame(hSteamPipe)
                    while manualGetNext(hSteamPipe, callbackBuffer) {
                        let callbackID = callbackBuffer.load(fromByteOffset: 4, as: Int32.self)
                        let param = callbackBuffer.load(fromByteOffset: 8,
                                                        as: UnsafeMutableRawPointer?.self)
                        let size = callbackBuffer.load(fromByteOffset: 16, as: Int32.self)
                        if callbackID == 1102, let param, size >= 12 {
                            lastStoreResult = param.load(fromByteOffset: 8, as: Int32.self)
                            storeCallbackSeen = true
                        }
                        manualFreeLast(hSteamPipe)
                    }
                } else {
                    runCallbacks?()
                }
                usleep(100_000)
            }
        }
        func waitForStore(_ attempts: Int) -> Int32? {
            if !useManualDispatch {
                pump(attempts < 80 ? attempts : 80)
                return nil
            }
            for _ in 0..<attempts {
                if storeCallbackSeen { return lastStoreResult }
                pump(1)
            }
            return lastStoreResult
        }

        // Give the client time to load its cached stats before touching bits.
        if let getNumAchievements {
            var attempts = 0
            while attempts < 30 && getNumAchievements(statsInterface) == 0 {
                pump(1)
                attempts += 1
            }
        } else {
            pump(10)
        }

        let selectedSet = Set(selected)
        let allSet = Set(all)
        func set(_ id: String) -> Bool {
            id.withCString { setAchievement(statsInterface, $0) }
        }
        func clear(_ id: String) -> Bool {
            guard let clearAchievement else { return false }
            return id.withCString { clearAchievement(statsInterface, $0) }
        }
        func isAchieved(_ id: String) -> Bool? {
            guard let getAchievement else { return nil }
            var achieved = false
            let ok = id.withCString { getAchievement(statsInterface, $0, &achieved) }
            return ok ? achieved : nil
        }

        var stored = 0
        var cleared = 0
        var clearAttempts = 0
        func applySelection() {
            stored = 0
            cleared = 0
            clearAttempts = 0
            if all.isEmpty {
                for id in selected where set(id) { stored += 1 }
                return
            }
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
        func stateMismatches() -> [String]? {
            guard getAchievement != nil else { return nil }
            var wrong: [String] = []
            let expectedUnlocked = selectedSet.union(selected)
            let expectedLocked = allSet.subtracting(expectedUnlocked)
            for id in expectedUnlocked where isAchieved(id) != true { wrong.append(id) }
            for id in expectedLocked where isAchieved(id) != false { wrong.append(id) }
            return wrong
        }
        var beforeAchieved = Set<String>()
        if getAchievement != nil {
            for id in allSet.union(selectedSet) where isAchieved(id) == true {
                beforeAchieved.insert(id)
            }
        }

        applySelection()
        storeCallbackSeen = false
        lastStoreResult = nil
        guard storeStats(statsInterface) else {
            return emit(Answer(ok: false, owned: true,
                               message: "Steam rejected the achievement update. Make sure you are signed in to the account that owns this game."), code: 1)
        }
        var storeResult = waitForStore(150)
        if useManualDispatch, storeResult == nil {
            return emit(Answer(ok: false, owned: true,
                               message: "Steam did not confirm the achievement update in time. Close any running game, keep Steam open, and try again."), code: 1)
        }
        if let storeResult, storeResult != 1 {
            return emit(Answer(ok: false, owned: true,
                               message: "Steam rejected the achievement update (result \(storeResult)). Restart Steam and try again."), code: 1)
        }
        pump(5)

        // Steam can occasionally ignore a clear/set while its stats are still
        // loading. Verify the local state and retry the wrong bits once before
        // telling the user the profile was updated.
        var wrong = stateMismatches() ?? []
        if !wrong.isEmpty {
            for id in wrong {
                if selectedSet.contains(id) || selected.contains(id) { _ = set(id) }
                else if clearAchievement != nil { _ = clear(id) }
            }
            storeCallbackSeen = false
            lastStoreResult = nil
            guard storeStats(statsInterface) else {
                return emit(Answer(ok: false, owned: true,
                                   message: "Steam rejected the retried achievement update. Restart Steam and try again."), code: 1)
            }
            storeResult = waitForStore(120)
            if useManualDispatch, storeResult == nil {
                return emit(Answer(ok: false, owned: true,
                                   message: "Steam did not confirm the retried achievement update in time. Restart Steam and try again."), code: 1)
            }
            if let storeResult, storeResult != 1 {
                return emit(Answer(ok: false, owned: true,
                                   message: "Steam rejected the retried achievement update (result \(storeResult)). Restart Steam and try again."), code: 1)
            }
            wrong = stateMismatches() ?? []
        }
        if !wrong.isEmpty {
            return emit(Answer(ok: false, owned: true,
                               message: "Steam did not apply \(wrong.count) achievement change\(wrong.count == 1 ? "" : "s"). Close the game, restart Steam, and try again."), code: 1)
        }

        if selected.isEmpty {
            if getAchievement == nil, clearAttempts > 0 {
                if cleared == 0 {
                    return emit(Answer(ok: false, owned: true,
                                       message: "Steam did not clear any achievements from your profile. Try again after starting a game once or restarting Steam."), code: 1)
                }
                if cleared < clearAttempts {
                    return emit(Answer(ok: false, owned: true,
                                       message: "Steam cleared \(cleared) of \(clearAttempts) achievements from your Steam profile. Try again after restarting Steam."), code: 1)
                }
            }
            let clearedNow = getAchievement != nil ? beforeAchieved.count : cleared
            var message: String
            if clearedNow > 0 {
                message = "Cleared \(clearedNow) achievement\(clearedNow == 1 ? "" : "s") from your Steam profile."
            } else {
                message = "All of these achievements were already locked on your Steam profile."
            }
            message += " It can take a few minutes for your profile to refresh."
            return emit(Answer(ok: true, owned: true, message: message), code: 0)
        }

        if stored == 0 && getAchievement == nil {
            return emit(Answer(ok: false, owned: true,
                               message: "Steam did not accept any of the selected achievement IDs. Make sure the game has been opened once and Steam is signed in to the owner account."), code: 1)
        }
        let allStored = stored == selected.count || getAchievement != nil
        var message: String
        if allStored {
            message = "Uploaded \(selected.count) of \(selected.count) selected achievement\(selected.count == 1 ? "" : "s") to your Steam profile."
        } else {
            message = "Steam accepted \(stored) of \(selected.count) selected achievements."
        }
        let unselected = allSet.subtracting(selectedSet)
        let newlyLocked = getAchievement != nil
            ? beforeAchieved.intersection(unselected).count
            : cleared
        if getAchievement == nil, clearAttempts > 0, cleared < clearAttempts {
            message += " Steam locked \(cleared) of \(clearAttempts) unselected achievements."
        } else if newlyLocked > 0 {
            message += " Locked \(newlyLocked) unselected achievement\(newlyLocked == 1 ? "" : "s")."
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
