import Foundation

enum HubcapCredentialStore {
    private static let defaultsKey = "hubcap.apiKey"
    private static let keychainService = "com.macsteam.hubcap"
    private static let keychainAccount = "apiKey"

    static var apiKey: String? {
        if let key = KeychainStore.read(account: keychainAccount, service: keychainService),
           let validated = validatedKey(key) {
            return validated
        }

        // Older builds put this credential in defaults. Move it into Keychain
        // when possible and leave the legacy copy intact if Keychain is unavailable.
        guard let key = UserDefaults.standard.string(forKey: defaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              let validated = validatedKey(key)
        else {
            return nil
        }
        do {
            try KeychainStore.write(validated, account: keychainAccount, service: keychainService)
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        } catch {
            // Continue using the legacy value for this run; a later write can retry.
        }
        return validated
    }

    /// Hubcap's key shape: "smm_" then 96 hex digits, as the Store's Connect checks.
    static func validatedKey(_ raw: String) -> String? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.range(of: #"^smm_[0-9a-f]{96}$"#, options: .regularExpression) != nil ? key : nil
    }

    static func save(_ value: String) throws {
        guard let key = validatedKey(value) else { throw HubcapClientError.invalidAPIKey }
        try KeychainStore.write(key, account: keychainAccount, service: keychainService)
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    static func remove() throws {
        try KeychainStore.delete(account: keychainAccount, service: keychainService)
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }
}
