import Foundation

struct HubcapGame: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let appType: String?
    let manifestAvailable: Bool
    let headerImageURL: URL?

    var appID: Int? { Int(id) }

    init(
        id: String,
        name: String,
        appType: String? = nil,
        manifestAvailable: Bool = true,
        headerImageURL: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.appType = appType
        self.manifestAvailable = manifestAvailable
        self.headerImageURL = headerImageURL
    }
}

struct HubcapUserStats: Decodable, Sendable {
    let userID: String
    let dailyUsage: Int
    let dailyLimit: Int
    let canMakeRequests: Bool
    let apiKeyExpiresAt: String?

    enum CodingKeys: String, CodingKey {
        case userID = "user_id"
        case dailyUsage = "daily_usage"
        case dailyLimit = "daily_limit"
        case canMakeRequests = "can_make_requests"
        case apiKeyExpiresAt = "api_key_expires_at"
    }
}

enum HubcapClientError: LocalizedError {
    case invalidAPIKey
    case unauthorized
    case rateLimited
    case unavailable
    case http(Int)
    case invalidResponse(endpoint: String, preview: String)
    case invalidLuaResponse(appID: Int, preview: String)

    var errorDescription: String? {
        switch self {
        case .invalidAPIKey:
            return "Enter a valid Hubcap API key."
        case .unauthorized:
            return "The Hubcap API key is invalid, expired, or unauthorized."
        case .rateLimited:
            return "Hubcap's daily API limit for this key has been reached."
        case .unavailable:
            return "Hubcap doesn't have a Lua manifest for this game."
        case .http(let status):
            return "Hubcap returned HTTP \(status)."
        case .invalidResponse(let endpoint, let preview):
            return "Hubcap returned an unexpected response from \(endpoint): \(preview)"
        case .invalidLuaResponse(let appID, let preview):
            return "Hubcap returned invalid Lua for App \(appID). Response starts with: \(preview)"
        }
    }
}

final class HubcapClient: @unchecked Sendable {
    static let apiKeysURL = URL(string: "https://hubcapmanifest.com/api-keys/")!

    private let session: URLSession
    private let baseURL = URL(string: "https://hubcapmanifest.com")!

    init(session: URLSession = .shared) {
        self.session = session
    }

    func userStats(apiKey: String) async throws -> HubcapUserStats {
        let request = try makeRequest(
            url: baseURL.appendingPathComponent("/api/v1/user/stats"),
            apiKey: apiKey,
            accept: "application/json"
        )
        let (data, response) = try await session.data(for: request)
        try validate(response)

        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            bytes.removeFirst(3)
        }

        do {
            return try JSONDecoder().decode(HubcapUserStats.self, from: bytes)
        } catch {
            throw HubcapClientError.invalidResponse(
                endpoint: "/api/v1/user/stats",
                preview: responsePreview(data)
            )
        }
    }

    func downloadLuaText(appID: Int, apiKey: String) async throws -> String {
        let request = try makeRequest(
            url: baseURL.appendingPathComponent("/api/v1/lua/\(appID)"),
            apiKey: apiKey,
            accept: "text/plain"
        )
        let (data, response) = try await session.data(for: request)
        try validate(response)

        guard !data.isEmpty else {
            throw HubcapClientError.unavailable
        }

        // Hubcap returns the Lua script as the response body. Decode the body directly instead of
        // round-tripping it through a temporary .lua file and Foundation's file-format detection.
        var text = String(decoding: data, as: UTF8.self)
        if text.unicodeScalars.first == "\u{FEFF}" {
            text.removeFirst()
        }

        guard LuaManifestParser.containsAddApp(text) else {
            throw HubcapClientError.invalidLuaResponse(appID: appID, preview: preview(of: text))
        }

        return text
    }

    func downloadManifestArchive(appID: Int, apiKey: String) async throws -> Data {
        let request = try makeRequest(
            url: baseURL.appendingPathComponent("/api/v1/manifest/\(appID)"),
            apiKey: apiKey, accept: "application/zip"
        )
        let (data, response) = try await session.data(for: request)
        try validate(response)
        guard data.count >= 4, data.count <= 128 * 1024 * 1024,
              data.starts(with: [0x50, 0x4b, 0x03, 0x04]) else {
            throw HubcapClientError.invalidResponse(
                endpoint: "/api/v1/manifest/\(appID)", preview: "Expected a manifest ZIP archive."
            )
        }
        return data
    }

    private func preview(of text: String) -> String {
        let compact = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(compact.prefix(120))
    }

    private func makeRequest(url: URL, apiKey: String, accept: String) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.range(
            of: #"^smm_[0-9a-f]{96}$"#,
            options: .regularExpression
        ) != nil else {
            throw HubcapClientError.invalidAPIKey
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("macSteam Hubcap Client", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 60
        return request
    }

    private func responsePreview(_ data: Data) -> String {
        let text = String(decoding: data.prefix(240), as: UTF8.self)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "<empty body>" : text
    }

    private func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw HubcapClientError.http(-1)
        }

        switch http.statusCode {
        case 200...299:
            return
        case 401, 403:
            throw HubcapClientError.unauthorized
        case 404:
            throw HubcapClientError.unavailable
        case 429:
            throw HubcapClientError.rateLimited
        default:
            throw HubcapClientError.http(http.statusCode)
        }
    }
}
