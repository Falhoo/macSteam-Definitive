import XCTest
@testable import MacsteamApp

final class SteamStoreClientTests: XCTestCase {
    func testMetadataRequestsStayWithinSmallBatches() {
        let appIDs = Array(1...47)

        let batches = SteamStoreClient.metadataBatches(appIDs)

        XCTAssertEqual(batches.map(\.count), [20, 20, 7])
        XCTAssertTrue(batches.allSatisfy { $0.count <= SteamStoreClient.metadataBatchSize })
        XCTAssertEqual(batches.flatMap { $0 }, appIDs)
    }

    func testMetadataBatchesAreEmptyForNoAppIDs() {
        XCTAssertTrue(SteamStoreClient.metadataBatches([]).isEmpty)
    }

    func testArtworkCacheKeyIsStableAndDistinct() {
        let a = SteamStoreClient.artworkCacheKey(Data("art-a".utf8))
        let again = SteamStoreClient.artworkCacheKey(Data("art-a".utf8))
        let b = SteamStoreClient.artworkCacheKey(Data("art-b".utf8))
        XCTAssertEqual(a, again)
        XCTAssertNotEqual(a, b)
    }

    func testGetItemsParsesHashedHeaderURL() {
        let json = """
        {"response":{"store_items":[{"appid":1912410,"name":"Minecraft Dungeons II","type":0,
         "assets":{"header":"86cbba83c1aaffa0b0efa4197ce29c2264ea9dc2/header.jpg"}}]}}
        """
        let items = SteamStoreClient.parseGetItems(Data(json.utf8))
        XCTAssertEqual(items[1912410]?.headerURL,
                       "https://shared.steamstatic.com/store_item_assets/steam/apps/1912410/86cbba83c1aaffa0b0efa4197ce29c2264ea9dc2/header.jpg")
        XCTAssertEqual(items[1912410]?.name, "Minecraft Dungeons II")
    }

    func testAppDetailsHeaderFallbackExtractsAllowedURL() {
        let json = """
        {"2215200":{"success":true,"data":{"name":"LEGO Batman",
         "header_image":"https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/2215200/hash/header.jpg?t=1"}}}
        """
        XCTAssertEqual(SteamStoreClient.appDetailsHeaderURL(Data(json.utf8), appID: 2215200),
                       "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/2215200/hash/header.jpg?t=1")
        let failed = """
        {"2215200":{"success":false}}
        """
        XCTAssertNil(SteamStoreClient.appDetailsHeaderURL(Data(failed.utf8), appID: 2215200))
        let disallowed = """
        {"2215200":{"success":true,"data":{"header_image":"https://example.com/header.jpg"}}}
        """
        XCTAssertNil(SteamStoreClient.appDetailsHeaderURL(Data(disallowed.utf8), appID: 2215200))
    }
}
