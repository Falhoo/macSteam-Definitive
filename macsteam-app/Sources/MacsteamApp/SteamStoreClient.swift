// Steam store name/art resolver
import AppKit
import CryptoKit
import Foundation

struct StoreAppInfo: Sendable, Equatable, Codable {
    let name: String
    let headerURL: String?
    var isDLC: Bool = false
    var parentAppID: Int? = nil
}

actor SteamStoreClient {
    static let shared = SteamStoreClient()

    private static let metadataTTL: TimeInterval = 7 * 24 * 60 * 60
    private static let imageTTL: TimeInterval = 60 * 24 * 60 * 60
    private static let imageCacheCap = 128 << 20
    static let metadataBatchSize = 20

    private struct MetaRecord: Codable {
        let info: StoreAppInfo
        let fetchedAt: Date
    }

    private var metaCache: [Int: MetaRecord] = [:]
    private var metaLoaded = false
    private var headerMisses: Set<Int> = []
    private var headerResolutions: [Int: Task<String?, Never>] = [:]
    private var metaDirty = false
    private var metaSaveTask: Task<Void, Never>?

    private enum ImageFetchResult: Sendable {
        case success(Data)
        case notFound
        case transientFailure
    }

    private var inFlightImages: [String: Task<ImageFetchResult, Never>] = [:]
    /// Missing URLs stay out of the queue briefly so scrolling grids do not retry
    /// the same 404 header over and over while their resolved hashed URL loads.
    private var failedImageURLs: [String: Date] = [:]
    private static let imageFailureTTL: TimeInterval = 10 * 60
    // Scroll-time lookups must stay in memory. Disk reads are moved off the
    // main actor, and the cache keeps recently shown Store artwork hot.
    private var memoryImages: [String: Data] = [:]
    private var memoryImageOrder: [String] = []
    private let memoryImageLimit = 256

    private let session: URLSession
    private let artworkDir: URL
    private let metaFile: URL

    private static let allowedHostSuffixes = [
        ".steamstatic.com",
        ".steampowered.com",
        ".steamcdn-a.akamaihd.net",
    ]

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.requestCachePolicy = .useProtocolCachePolicy
        cfg.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 128 << 20, directory: nil)
        cfg.timeoutIntervalForRequest = 15
        cfg.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: cfg)

        artworkDir = Paths.configDir.appendingPathComponent("artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: artworkDir, withIntermediateDirectories: true)
        metaFile = artworkDir.appendingPathComponent("metadata.json")

        Self.pruneImageCache(in: artworkDir)
    }

    // MARK: - Metadata persistence

    private func loadMetaCacheIfNeeded() {
        guard !metaLoaded else { return }
        metaLoaded = true
        guard let data = try? Data(contentsOf: metaFile),
              let decoded = try? JSONDecoder().decode([Int: MetaRecord].self, from: data) else { return }
        metaCache = decoded
    }

    private func saveMetaCache() {
        guard let data = try? JSONEncoder().encode(metaCache) else { return }
        Self.writeAtomically(data, to: metaFile)
    }

    /// Coalesces metadata writes when many cards resolve one header each while
    /// scrolling; encoding and writing the whole cache per card blocked the actor.
    private func scheduleMetaSave() {
        metaDirty = true
        guard metaSaveTask == nil else { return }
        metaSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled else { return }
            await self.flushMetaSave()
        }
    }

    private func flushMetaSave() {
        metaSaveTask = nil
        guard metaDirty else { return }
        metaDirty = false
        saveMetaCache()
    }

    // MARK: - Name + header resolution

    func resolve(appIDs: [Int]) async -> [Int: StoreAppInfo] {
        let wanted = Set(appIDs.filter { $0 > 0 })
        guard !wanted.isEmpty else { return [:] }

        loadMetaCacheIfNeeded()
        let now = Date()
        var result: [Int: StoreAppInfo] = [:]
        var missing: [Int] = []
        for id in wanted {
            if let rec = metaCache[id], now.timeIntervalSince(rec.fetchedAt) < Self.metadataTTL {
                result[id] = rec.info
            } else {
                missing.append(id)
            }
        }
        guard !missing.isEmpty else { return result }

        for batch in Self.metadataBatches(missing) {
            guard let url = Self.getItemsURL(for: batch) else { continue }
            do {
                let (data, response) = try await session.data(from: url)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { continue }
                for (id, info) in Self.parseGetItems(data) {
                    metaCache[id] = MetaRecord(info: info, fetchedAt: now)
                    result[id] = info
                }
            } catch {
                continue
            }
        }
        scheduleMetaSave()
        return result
    }

    static func metadataBatches(_ appIDs: [Int]) -> [[Int]] {
        stride(from: 0, to: appIDs.count, by: metadataBatchSize).map { start in
            Array(appIDs[start..<min(start + metadataBatchSize, appIDs.count)])
        }
    }

    private static func getItemsURL(for appIDs: [Int]) -> URL? {
        let ids = appIDs.map { ["appid": $0] }
        let payload: [String: Any] = [
            "ids": ids,
            "context": ["language": "english", "country_code": "US"],
            "data_request": ["include_basic_info": true, "include_assets": true],
        ]
        guard let json = try? JSONSerialization.data(withJSONObject: payload),
              let jsonString = String(data: json, encoding: .utf8) else { return nil }

        var comps = URLComponents(string: "https://api.steampowered.com/IStoreBrowseService/GetItems/v1")
        comps?.queryItems = [URLQueryItem(name: "input_json", value: jsonString)]
        return comps?.url
    }

    static func parseGetItems(_ data: Data) -> [Int: StoreAppInfo] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let response = root["response"] as? [String: Any],
              let items = response["store_items"] as? [[String: Any]] else { return [:] }

        var out: [Int: StoreAppInfo] = [:]
        for item in items {
            guard let appid = item["appid"] as? Int else { continue }
            let name = (item["name"] as? String) ?? ""
            var header: String?
            if let assets = item["assets"] as? [String: Any],
               let h = assets["header"] as? String, !h.isEmpty {
                header = "https://shared.steamstatic.com/store_item_assets/steam/apps/\(appid)/\(h)"
            }
            if name.isEmpty && header == nil { continue }
            let isDLC = (item["type"] as? Int) == 4
            var parent: Int?
            if let related = item["related_items"] as? [String: Any] {
                parent = related["parent_appid"] as? Int
            }
            out[appid] = StoreAppInfo(name: name, headerURL: header, isDLC: isDLC, parentAppID: parent)
        }
        return out
    }

    /// A fresh header URL already learned from GetItems, if one is cached.
    func cachedHeaderURL(for appID: Int) -> String? {
        guard appID > 0 else { return nil }
        loadMetaCacheIfNeeded()
        guard let rec = metaCache[appID],
              Date().timeIntervalSince(rec.fetchedAt) < Self.metadataTTL,
              let header = rec.info.headerURL, !header.isEmpty else { return nil }
        return header
    }

    /// Resolves the hashed Steam header URL for an app when the legacy
    /// `/steam/apps/<id>/header.jpg` path no longer exists. Cached metadata is
    /// used first, then GetItems, then the store page's `header_image`.
    func resolvedHeaderURL(for appID: Int, fallback: String? = nil) async -> String? {
        guard appID > 0 else { return fallback }
        if let cached = cachedHeaderURL(for: appID) { return cached }
        loadMetaCacheIfNeeded()
        if headerMisses.contains(appID) { return fallback }
        if let running = headerResolutions[appID] {
            return await running.value ?? fallback
        }

        let task = Task<String?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.resolveHeaderURLOverNetwork(for: appID)
        }
        headerResolutions[appID] = task
        let resolved = await task.value
        headerResolutions[appID] = nil
        return resolved ?? fallback
    }

    private func resolveHeaderURLOverNetwork(for appID: Int) async -> String? {
        guard await StoreArtworkGate.metadata.acquire() else { return nil }
        let infos = await resolve(appIDs: [appID])
        let getItemsHeader = infos[appID]?.headerURL
        var result: String?
        if let getItemsHeader, !getItemsHeader.isEmpty {
            result = getItemsHeader
        } else if let header = await detailsHeaderURL(appID) {
            let base = infos[appID] ?? metaCache[appID]?.info
            metaCache[appID] = MetaRecord(
                info: StoreAppInfo(name: base?.name ?? "", headerURL: header,
                                   isDLC: base?.isDLC ?? false,
                                   parentAppID: base?.parentAppID),
                fetchedAt: Date())
            scheduleMetaSave()
            result = header
        } else {
            headerMisses.insert(appID)
        }
        await StoreArtworkGate.metadata.release()
        return result
    }

    /// Drops a cached header that failed to download and asks Steam again.
    func refreshHeaderURL(for appID: Int) async -> String? {
        guard appID > 0 else { return nil }
        loadMetaCacheIfNeeded()
        metaCache.removeValue(forKey: appID)
        headerMisses.remove(appID)
        return await resolvedHeaderURL(for: appID, fallback: nil)
    }

    private func detailsHeaderURL(_ appID: Int) async -> String? {
        guard let url = URL(string: "https://store.steampowered.com/api/appdetails?appids=\(appID)&l=english&cc=US") else {
            return nil
        }
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return Self.appDetailsHeaderURL(data, appID: appID)
        } catch {
            return nil
        }
    }

    static func appDetailsHeaderURL(_ data: Data, appID: Int) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = root[String(appID)] as? [String: Any],
              entry["success"] as? Bool == true,
              let app = entry["data"] as? [String: Any],
              let header = app["header_image"] as? String,
              !header.isEmpty, isAllowed(header) else { return nil }
        return header
    }

    // MARK: - Header images

    func imageData(for headerURL: String?) async -> Data? {
        guard let headerURL, Self.isAllowed(headerURL), let remote = URL(string: headerURL) else {
            return nil
        }

        if let cached = memoryImages[headerURL] {
            touchMemoryImage(headerURL)
            return cached
        }
        if let failed = failedImageURLs[headerURL],
           Date().timeIntervalSince(failed) < Self.imageFailureTTL {
            return nil
        }

        if let existing = inFlightImages[headerURL] {
            switch await existing.value {
            case .success(let data): return data
            case .notFound, .transientFailure: return nil
            }
        }

        let cacheFile = artworkDir.appendingPathComponent(Self.cacheKey(headerURL) + ".jpg")
        let task = Task<ImageFetchResult, Never> { [session] in
            // Disk cache reads run inside this task, never on the UI actor.
            if let data = try? Data(contentsOf: cacheFile) {
                try? FileManager.default.setAttributes([.modificationDate: Date()],
                                                       ofItemAtPath: cacheFile.path)
                return .success(data)
            }
            // Steam already keeps header art for most owned games in its
            // librarycache. Reading it first avoids a network round trip and
            // makes scrolling the Games grid paint almost immediately.
            if let appID = Self.appID(fromHeaderURL: headerURL),
               let local = Self.localSteamHeaderFile(appID: appID),
               let data = try? Data(contentsOf: local), !data.isEmpty {
                return .success(data)
            }
            do {
                let (data, response) = try await session.data(from: remote)
                guard let http = response as? HTTPURLResponse else { return .transientFailure }
                guard http.statusCode == 200, !data.isEmpty else { return .notFound }
                Self.writeAtomically(data, to: cacheFile)
                return .success(data)
            } catch {
                return .transientFailure
            }
        }
        inFlightImages[headerURL] = task
        let result = await task.value
        inFlightImages[headerURL] = nil
        switch result {
        case .success(let data):
            failedImageURLs.removeValue(forKey: headerURL)
            storeMemoryImage(data, for: headerURL)
            return data
        case .notFound:
            failedImageURLs[headerURL] = Date()
            return nil
        case .transientFailure:
            return nil
        }
    }

    private func storeMemoryImage(_ data: Data, for url: String) {
        guard data.count <= 2 << 20 else { return }
        memoryImages[url] = data
        touchMemoryImage(url)
        while memoryImageOrder.count > memoryImageLimit {
            let old = memoryImageOrder.removeFirst()
            memoryImages.removeValue(forKey: old)
        }
    }

    private func touchMemoryImage(_ url: String) {
        if let index = memoryImageOrder.firstIndex(of: url) {
            memoryImageOrder.remove(at: index)
        }
        memoryImageOrder.append(url)
    }

    // MARK: - Helpers

    /// Pulls the app ID out of Steam header URLs such as
    /// `https://shared.steamstatic.com/store_item_assets/steam/apps/220440/header.jpg`.
    nonisolated static func appID(fromHeaderURL urlString: String?) -> Int? {
        guard let urlString, let url = URL(string: urlString) else { return nil }
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "apps"), index + 1 < parts.count else { return nil }
        return Int(parts[index + 1])
    }

    /// Local header art Steam's own client has already downloaded for a game.
    nonisolated static func localSteamHeaderFile(appID: Int,
                                                 steamRoot: URL = Paths.steamRoot) -> URL? {
        let dir = steamRoot
            .appendingPathComponent("appcache", isDirectory: true)
            .appendingPathComponent("librarycache", isDirectory: true)
            .appendingPathComponent(String(appID), isDirectory: true)
        for name in ["header.jpg", "library_header.jpg"] {
            let file = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: file.path) { return file }
        }
        return nil
    }

    static func isAllowed(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return false }
        return allowedHostSuffixes.contains { host == String($0.dropFirst()) || host.hasSuffix($0) }
    }

    private static func cacheKey(_ urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The decoder cache uses the exact URL key; keep it shared with the disk
    /// cache key so the same artwork cannot be miss-cached twice.
    nonisolated static func artworkCacheKey(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static func writeAtomically(_ data: Data, to url: URL) {
        try? data.write(to: url, options: .atomic)
    }

    private static func pruneImageCache(in dir: URL) {
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
            guard let entries = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else { return }

            struct Item { let url: URL; let mtime: Date; let size: Int }
            let now = Date()
            var items: [Item] = []
            for url in entries where url.pathExtension == "jpg" {
                guard let vals = try? url.resourceValues(forKeys: Set(keys)),
                      vals.isRegularFile == true else { continue }
                let mtime = vals.contentModificationDate ?? .distantPast
                let size = vals.fileSize ?? 0
                if now.timeIntervalSince(mtime) > Self.imageTTL {
                    try? fm.removeItem(at: url)
                } else {
                    items.append(Item(url: url, mtime: mtime, size: size))
                }
            }

            var total = items.reduce(0) { $0 + $1.size }
            guard total > Self.imageCacheCap else { return }
            for item in items.sorted(by: { $0.mtime < $1.mtime }) {
                try? fm.removeItem(at: item.url)
                total -= item.size
                if total <= Self.imageCacheCap { break }
            }
        }
    }
}

/// Bounds concurrent background work started by scrolling grids so a burst of
/// visible cards cannot swamp the main thread or the metadata endpoint.
actor StoreArtworkGate {
    static let metadata = StoreArtworkGate(limit: 4)
    static let decode = StoreArtworkGate(limit: 6)

    private let limit: Int
    private var active = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if active < limit {
            active += 1
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    waiters.append((id, continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(returning: false)
    }

    func release() {
        active = max(0, active - 1)
        while active < limit, !waiters.isEmpty {
            let waiter = waiters.removeFirst()
            active += 1
            waiter.continuation.resume(returning: true)
        }
    }
}

@MainActor
final class StoreArtLoader {
    private struct ImageJob {
        let appID: Int
        let headerURL: String?
        let targetWidth: CGFloat
        let onImage: (Int, NSImage) -> Void
    }

    private var resolved: [Int: StoreAppInfo] = [:]
    private var images: [Int: NSImage] = [:]
    private var loadingImages: Set<Int> = []
    private var resolving: Set<Int> = []
    private var pendingImageJobs: [ImageJob] = []
    private var activeImageJobs = 0
    private let maxConcurrentImageJobs = 6

    func name(for appID: Int) -> String? {
        let n = resolved[appID]?.name
        return (n?.isEmpty == false) ? n : nil
    }

    func image(for appID: Int) -> NSImage? { images[appID] }

    private func queueImage(appID: Int, headerURL: String?, targetWidth: CGFloat,
                            onImage: @escaping (Int, NSImage) -> Void) {
        guard headerURL != nil, images[appID] == nil,
              loadingImages.insert(appID).inserted else { return }
        pendingImageJobs.append(ImageJob(appID: appID, headerURL: headerURL,
                                         targetWidth: targetWidth, onImage: onImage))
        drainImageJobs()
    }

    private func drainImageJobs() {
        while activeImageJobs < maxConcurrentImageJobs, !pendingImageJobs.isEmpty {
            let job = pendingImageJobs.removeFirst()
            activeImageJobs += 1
            Task { [weak self] in
                // Decode off the main thread; one failed/cancelled image releases
                // its queue slot so the rest of the grid still loads.
                let data = await SteamStoreClient.shared.imageData(for: job.headerURL)
                let image: NSImage?
                if let data {
                    image = job.targetWidth > 0
                        ? await StoreArtLoader.decodeAsync(data, targetWidth: job.targetWidth,
                                                           cacheKey: job.headerURL)
                        : NSImage(data: data)
                } else {
                    image = nil
                }
                guard let self else { return }
                self.loadingImages.remove(job.appID)
                self.activeImageJobs = max(0, self.activeImageJobs - 1)
                if let image {
                    self.images[job.appID] = image
                    job.onImage(job.appID, image)
                }
                self.drainImageJobs()
            }
        }
    }

    /// Resolves store names only, reporting each batch once so observing models
    /// do not publish thousands of one-entry dictionary changes on launch.
    func resolveNames(_ appIDs: [Int], onNames: @escaping ([Int: String]) -> Void) {
        let ids = appIDs.filter { $0 > 0 }
        guard !ids.isEmpty else { return }
        var found: [Int: String] = [:]
        for id in ids {
            if let n = name(for: id) { found[id] = n }
        }
        if !found.isEmpty { onNames(found) }

        let need = ids.filter { resolved[$0] == nil && resolving.insert($0).inserted }
        guard !need.isEmpty else { return }
        Task { [weak self] in
            let infos = await SteamStoreClient.shared.resolve(appIDs: need)
            guard let self else { return }
            for id in need { self.resolving.remove(id) }
            var loaded: [Int: String] = [:]
            for (id, info) in infos {
                self.resolved[id] = info
                if !info.name.isEmpty { loaded[id] = info.name }
            }
            if !loaded.isEmpty { onNames(loaded) }
        }
    }

    func load(_ appIDs: [Int], artWidth: CGFloat,
              onName: @escaping (Int, String) -> Void,
              onArt: @escaping (Int, NSImage) -> Void) {
        let ids = appIDs.filter { $0 > 0 }
        guard !ids.isEmpty else { return }
        for id in ids {
            if let n = name(for: id) { onName(id, n) }
            if let img = image(for: id) { onArt(id, img) }
            if let info = resolved[id] {
                queueImage(appID: id, headerURL: info.headerURL,
                           targetWidth: artWidth, onImage: onArt)
            }
        }
        // Skip ids already resolved or in flight: two reloads on the same turn
        // (AppsModel.init and GamesPage.onAppear) must not fetch the same list twice.
        let need = ids.filter { resolved[$0] == nil && resolving.insert($0).inserted }
        guard !need.isEmpty else { return }
        Task { [weak self] in
            let infos = await SteamStoreClient.shared.resolve(appIDs: need)
            guard let self else { return }
            for id in need { self.resolving.remove(id) }
            for (id, info) in infos {
                self.resolved[id] = info
                if !info.name.isEmpty { onName(id, info.name) }
            }
            for (id, info) in infos {
                self.queueImage(appID: id, headerURL: info.headerURL,
                                targetWidth: artWidth, onImage: onArt)
            }
        }
    }

    /// Synchronous cache hit for a scroll or a returning card, before any task
    /// or network work is started.
    static func cachedImage(for url: String, targetWidth: CGFloat) -> NSImage? {
        decodedCache.object(forKey: urlCacheKey(url, targetWidth: targetWidth))
    }

    private static func urlCacheKey(_ url: String, targetWidth: CGFloat) -> NSString {
        "w\(Int(targetWidth.rounded())):\(url)" as NSString
    }

    private static func cacheCost(_ image: NSImage) -> Int {
        Int(max(1, image.size.width * image.size.height * 4))
    }

    /// Decodes and downsamples on a background thread and caches by exact
    /// URL + width (the Store grid and detail view both ask for the same art).
    /// Simultaneous decodes are bounded and identical cards share one task.
    @MainActor
    static func decodeAsync(_ data: Data, targetWidth: CGFloat,
                            cacheKey urlKey: String? = nil) async -> NSImage? {
        if let urlKey, let cached = cachedImage(for: urlKey, targetWidth: targetWidth) {
            return cached
        }
        let dataKey = "\(targetWidth):\(SteamStoreClient.artworkCacheKey(data))"
        let cacheKey: NSString = urlKey.map { urlCacheKey($0, targetWidth: targetWidth) }
            ?? (dataKey as NSString)
        if let cached = decodedCache.object(forKey: cacheKey) { return cached }
        if let running = decodingImages[cacheKey as String] { return await running.value }

        let task = Task<NSImage?, Never> {
            guard await StoreArtworkGate.decode.acquire() else { return nil }
            let image = await Task.detached(priority: .userInitiated) {
                decode(data, targetWidth: targetWidth) ?? NSImage(data: data)
            }.value
            await StoreArtworkGate.decode.release()
            return image
        }
        decodingImages[cacheKey as String] = task
        let image = await task.value
        decodingImages[cacheKey as String] = nil
        if let image {
            decodedCache.setObject(image, forKey: cacheKey, cost: cacheCost(image))
        }
        return image
    }

    private static var decodingImages: [String: Task<NSImage?, Never>] = [:]

    private static let decodedCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 512
        cache.totalCostLimit = 192 << 20
        return cache
    }()

    nonisolated static func decode(_ data: Data, targetWidth: CGFloat) -> NSImage? {
        guard let src = NSBitmapImageRep(data: data) else { return NSImage(data: data) }
        let scale = targetWidth / CGFloat(src.pixelsWide)
        guard scale < 1 else {
            let img = NSImage(size: NSSize(width: src.pixelsWide, height: src.pixelsHigh))
            img.addRepresentation(src)
            return img
        }
        let size = NSSize(width: targetWidth, height: CGFloat(src.pixelsHigh) * scale)
        let img = NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            src.draw(in: rect)
            return true
        }
        return img
    }
}
