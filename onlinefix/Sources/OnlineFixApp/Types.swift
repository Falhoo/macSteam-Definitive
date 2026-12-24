import Foundation

// MARK: - Game model (same on-disk schema as the original manager)

struct PatchFlags: Codable, Equatable, Sendable {
    var inputAppID: Bool = false
    var overlayAppID: Bool = false
    var startupAppID: Bool = false
    var statsAppID: Bool = false
    var terrariaServerEnvironment: Bool = false

    init() {}

    enum CodingKeys: String, CodingKey {
        case inputAppID, overlayAppID, startupAppID, statsAppID, terrariaServerEnvironment
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inputAppID = try c.decodeIfPresent(Bool.self, forKey: .inputAppID) ?? false
        overlayAppID = try c.decodeIfPresent(Bool.self, forKey: .overlayAppID) ?? false
        startupAppID = try c.decodeIfPresent(Bool.self, forKey: .startupAppID) ?? false
        statsAppID = try c.decodeIfPresent(Bool.self, forKey: .statsAppID) ?? false
        terrariaServerEnvironment = try c.decodeIfPresent(Bool.self, forKey: .terrariaServerEnvironment) ?? false
    }
}

struct RepoPhoton: Codable, Equatable, Sendable {
    var realtime: String = ""
    var voice: String = ""

    init() {}
    init(realtime: String, voice: String) { self.realtime = realtime; self.voice = voice }

    enum CodingKeys: String, CodingKey { case realtime, voice }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        realtime = try c.decodeIfPresent(String.self, forKey: .realtime) ?? ""
        voice = try c.decodeIfPresent(String.self, forKey: .voice) ?? ""
    }
}

struct ManagedGame: Codable, Identifiable, Equatable, Sendable {
    var id: Int
    var name: String
    var imageURL: String?
    var keepRealAppID: Bool = true
    var patches: PatchFlags = PatchFlags()
    var phasmophobiaPhotonAppID: String = ""
    var picoPark2Photon: Bool = false
    var repoPhoton: RepoPhoton = RepoPhoton()

    enum CodingKeys: String, CodingKey {
        case id, name, imageURL, keepRealAppID, patches
        case phasmophobiaPhotonAppID, picoPark2Photon, repoPhoton
    }

    init(id: Int, name: String, imageURL: String? = nil) {
        self.id = id
        self.name = name
        self.imageURL = imageURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "App \(id)"
        imageURL = try c.decodeIfPresent(String.self, forKey: .imageURL)
        keepRealAppID = try c.decodeIfPresent(Bool.self, forKey: .keepRealAppID) ?? true
        patches = try c.decodeIfPresent(PatchFlags.self, forKey: .patches) ?? PatchFlags()
        phasmophobiaPhotonAppID = try c.decodeIfPresent(String.self, forKey: .phasmophobiaPhotonAppID) ?? ""
        picoPark2Photon = try c.decodeIfPresent(Bool.self, forKey: .picoPark2Photon) ?? false
        repoPhoton = try c.decodeIfPresent(RepoPhoton.self, forKey: .repoPhoton) ?? RepoPhoton()
    }
}

/// A game-files fix that this app installed (DLLs placed into the game folder).
struct FixRecord: Codable, Identifiable, Equatable, Sendable {
    var id: Int
    var gameName: String
    var installedAt: Date
    var files: [String]
    /// Size of each written file at install time. A path alone does not prove the
    /// fix is still in place: a Steam verify downloads the game's own file over it.
    var sizes: [String: Int64] = [:]

    enum CodingKeys: String, CodingKey { case id, gameName, installedAt, files, sizes }

    init(id: Int, gameName: String, installedAt: Date = Date(), files: [String],
         sizes: [String: Int64] = [:]) {
        self.id = id
        self.gameName = gameName
        self.installedAt = installedAt
        self.files = files
        self.sizes = sizes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        gameName = try c.decodeIfPresent(String.self, forKey: .gameName) ?? "App \(id)"
        installedAt = try c.decodeIfPresent(Date.self, forKey: .installedAt) ?? Date()
        files = try c.decodeIfPresent([String].self, forKey: .files) ?? []
        // An older record has no sizes; its files are still checked for existence.
        sizes = try c.decodeIfPresent([String: Int64].self, forKey: .sizes) ?? [:]
    }
}

struct GamesFile: Codable, Sendable {
    var games: [ManagedGame] = []
    var fixes: [FixRecord] = []
    /// Last game added, so the Fix screen can preselect it. Extra key for older
    /// versions of the app, which ignore what they don't decode.
    var lastAddedID: Int?

    enum CodingKeys: String, CodingKey { case games, fixes, lastAddedID }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        games = try c.decodeIfPresent([ManagedGame].self, forKey: .games) ?? []
        fixes = try c.decodeIfPresent([FixRecord].self, forKey: .fixes) ?? []
        lastAddedID = try c.decodeIfPresent(Int.self, forKey: .lastAddedID)
    }
}

/// Identifies the game whose patch sheet is open.
struct PatchTarget: Identifiable, Hashable {
    let id: Int
}
