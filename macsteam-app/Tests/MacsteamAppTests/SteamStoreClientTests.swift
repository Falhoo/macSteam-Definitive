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
}
