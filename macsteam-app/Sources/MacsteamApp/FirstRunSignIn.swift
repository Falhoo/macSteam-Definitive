// First run asks which Lua source to use once. The source and sign-in can be
// changed later in Settings, so cancelling or deferring must not reopen onboarding.
import AppKit

@MainActor
enum FirstRunSignIn {
    static let doneKey = "firstRunSignInDone"

    static var isDone: Bool { isDone(in: .standard) }

    static func isDone(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: doneKey)
    }

    static func markDone(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: doneKey)
    }

    /// Asks once the main window is ready. The choice is a one-time onboarding
    /// prompt; authentication can be completed or changed later in Settings.
    static func askIfNeeded() {
        guard !isDone else { return }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Which sign-in would you like to use?"
        alert.informativeText = "macSteam gets its manifests from the Lua source you pick. "
            + "Hubcap signs in with an API key; LuaTools signs in with Discord. "
            + "You can change this in Settings later."
        alert.addButton(withTitle: "Hubcap")
        alert.addButton(withTitle: "LuaTools")
        alert.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)

        let response = alert.runModal()
        // Persist dismissal regardless of choice. A cancelled OAuth flow, an
        // invalid key, or “Later” should not bring this prompt back next launch.
        markDone()

        switch response {
        case .alertFirstButtonReturn:
            LuaProvider.current = .hubcap
            askHubcapKey()
        case .alertSecondButtonReturn:
            LuaProvider.current = .luaTools
            signInWithDiscord()
        default:
            break
        }
    }

    private static func askHubcapKey() {
        let dialog = HubcapKeyDialog(apiKey: HubcapCredentialStore.apiKey) {
            NSWorkspace.shared.open(HubcapClient.apiKeysURL)
        }

        guard case .connect(let raw) = dialog.run() else { return }
        guard let key = HubcapCredentialStore.validatedKey(raw) else {
            presentAlert("That is not a Hubcap API key",
                         "Hubcap API keys start with smm_ and are 96 hex digits. Copy the whole "
                            + "key from hubcapmanifest.com/api-keys.", style: .warning)
            return
        }

        Task { @MainActor in
            do {
                // Only save after the API confirms the key. This also validates a
                // previously stored credential when onboarding is retried.
                _ = try await HubcapClient().userStats(apiKey: key)
                try HubcapCredentialStore.save(key)
                presentAlert("Connected to Hubcap",
                             "Hubcap is now your Lua source and your API key is saved.")
            } catch {
                presentAlert("Couldn't connect to Hubcap", error.localizedDescription, style: .warning)
            }
        }
    }

    private static func signInWithDiscord() {
        Task { @MainActor in
            do {
                if !(await LuaToolsAuth.shared.isSignedIn()) {
                    _ = try await LuaToolsAuth.shared.signIn()
                }
                guard await LuaToolsAuth.shared.isSignedIn() else {
                    throw LuaToolsAuthError.notSignedIn
                }
            } catch {
                // OAuth cancellation is a normal way to defer setup. Keep the
                // provider choice; Settings can restart authentication later.
                if let authError = error as? LuaToolsAuthError,
                   case .cancelled = authError { return }
                presentAlert("Couldn't sign in with Discord", error.localizedDescription, style: .warning)
            }
        }
    }
}
