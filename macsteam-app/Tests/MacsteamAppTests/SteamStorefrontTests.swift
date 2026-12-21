import XCTest
@testable import MacsteamApp

final class SteamStorefrontTests: XCTestCase {

    // MARK: appDetails

    private let paidAppJSON = #"""
    {
      "620": {
        "success": true,
        "data": {
          "name": "Portal 2",
          "short_description": "Think with portals &amp; friends.",
          "about_the_game": "<h2>About</h2><p>Hello <strong>world</strong> and <em>friends</em>.</p><ul><li>One</li><li>Two</li></ul><script>alert(1)</script>",
          "header_image": "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/620/header.jpg",
          "developers": ["Valve"],
          "publishers": ["Valve", "Electronic Arts"],
          "release_date": {"coming_soon": false, "date": "19 Apr, 2011"},
          "genres": [{"description": "Action"}, {"description": "Puzzle"}],
          "screenshots": [
            {"path_thumbnail": "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/620/ss_1.600x338.jpg", "path_full": "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/620/ss_1.1920x1080.jpg"},
            {"path_thumbnail": "http://insecure.example.com/thumb.jpg", "path_full": "http://insecure.example.com/full.jpg"}
          ],
          "is_free": false,
          "price_overview": {"currency": "USD", "initial": 999, "final": 499, "discount_percent": 50, "initial_formatted": "$9.99", "final_formatted": "$4.99"},
          "metacritic": {"score": 95},
          "drm_notice": "Requires Ubisoft Connect account<br>and Denuvo",
          "ext_user_account_notice": "Ubisoft Connect account (Supports Linking to Steam Account)"
        }
      }
    }
    """#

    func testAppDetailsParsesDiscountedUSDPriceMetadataAndDRM() throws {
        let details = try XCTUnwrap(StoreParsing.appDetails(Data(paidAppJSON.utf8), appID: 620))

        XCTAssertEqual(details.appID, 620)
        XCTAssertEqual(details.name, "Portal 2")
        XCTAssertEqual(details.shortDescription, "Think with portals & friends.")
        XCTAssertEqual(details.headerURL, "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/620/header.jpg")
        XCTAssertEqual(details.developers, ["Valve"])
        XCTAssertEqual(details.publishers, ["Valve", "Electronic Arts"])
        XCTAssertEqual(details.releaseDate, "19 Apr, 2011")
        XCTAssertFalse(details.comingSoon)
        XCTAssertEqual(details.genres, ["Action", "Puzzle"])
        XCTAssertEqual(details.metacritic, 95)

        // Unsafe screenshot URLs are dropped; the safe one keeps both sizes.
        XCTAssertEqual(details.screenshots.count, 1)
        let shot = try XCTUnwrap(details.screenshots.first)
        XCTAssertEqual(shot.thumbnail, "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/620/ss_1.600x338.jpg")
        XCTAssertEqual(shot.full, "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/620/ss_1.1920x1080.jpg")
        XCTAssertNotNil(shot.thumbnailURL)
        XCTAssertNotNil(shot.fullURL)

        // numeric USD cents from price_overview: final, initial, discount.
        XCTAssertEqual(details.price, StorePrice(finalCents: 499, initialCents: 999,
                                                 discountPercent: 50, isFree: false))
        XCTAssertEqual(details.price?.hasDiscount, true)

        let drm = try XCTUnwrap(details.drm)
        XCTAssertTrue(drm.hasDenuvo)
        XCTAssertEqual(drm.otherDRM, ["Ubisoft Connect"])
        XCTAssertEqual(drm.externalAccount, "Ubisoft Connect account")
        XCTAssertEqual(drm.severity, .critical)
        XCTAssertTrue(drm.isOutsideDRM)
        XCTAssertEqual(drm.badgeLabel, "Denuvo")
        XCTAssertEqual(drm.rawDRMNotice, "Requires Ubisoft Connect account · and Denuvo")
        XCTAssertEqual(drm.rawExternalAccountNotice, "Ubisoft Connect account (Supports Linking to Steam Account)")
        XCTAssertTrue(drm.summaryText.contains("Denuvo"))
        XCTAssertTrue(drm.summaryText.contains("Ubisoft Connect"))
        XCTAssertNotNil(drm.detailText)
        XCTAssertTrue(drm.accessibilitySummary.contains("Details:"))
    }

    func testAppDetailsParsesAboutRuns() throws {
        let details = try XCTUnwrap(StoreParsing.appDetails(Data(paidAppJSON.utf8), appID: 620))

        XCTAssertEqual(details.about.first, AboutRun(text: "About", style: .heading))
        XCTAssertTrue(details.about.contains(AboutRun(text: "world", style: .bold)))
        XCTAssertTrue(details.about.contains(AboutRun(text: "friends", style: .italic)))

        let joined = details.about.map(\.text).joined()
        XCTAssertEqual(joined, "About\n\nHello world and friends.\n\n•  One\n•  Two")
        XCTAssertFalse(joined.contains("alert"))
        XCTAssertFalse(joined.contains("<"))
    }

    func testAppDetailsFreeAppHasFreePriceAndNoDRM() throws {
        let json = #"""
        {
          "400": {
            "success": true,
            "data": {
              "name": "Portal",
              "short_description": "",
              "about_the_game": "",
              "is_free": true
            }
          }
        }
        """#
        let details = try XCTUnwrap(StoreParsing.appDetails(Data(json.utf8), appID: 400))

        XCTAssertEqual(details.appID, 400)
        XCTAssertEqual(details.name, "Portal")
        XCTAssertEqual(details.price, StorePrice(finalCents: 0, initialCents: nil,
                                                 discountPercent: 0, isFree: true))
        XCTAssertEqual(details.price?.hasDiscount, false)
        XCTAssertNil(details.drm)
        XCTAssertNil(details.headerURL)
        XCTAssertNil(details.metacritic)
        XCTAssertNil(details.releaseDate)
        XCTAssertFalse(details.comingSoon)
        XCTAssertTrue(details.screenshots.isEmpty)
        XCTAssertTrue(details.about.isEmpty)
        XCTAssertTrue(details.genres.isEmpty)
        XCTAssertTrue(details.developers.isEmpty)
        XCTAssertTrue(details.publishers.isEmpty)
    }

    func testAppDetailsUndiscountedPaidPriceHasNoInitialCents() throws {
        let json = #"""
        {
          "440": {
            "success": true,
            "data": {
              "name": "Team Fortress 2",
              "is_free": false,
              "price_overview": {"currency": "USD", "initial": 1999, "final": 1999, "discount_percent": 0, "initial_formatted": "$19.99", "final_formatted": "$19.99"}
            }
          }
        }
        """#
        let details = try XCTUnwrap(StoreParsing.appDetails(Data(json.utf8), appID: 440))
        XCTAssertEqual(details.price, StorePrice(finalCents: 1999, initialCents: nil,
                                                 discountPercent: 0, isFree: false))
        XCTAssertEqual(details.price?.hasDiscount, false)
    }

    func testAppDetailsFallsBackToFormattedPriceWhenCentsAreMissing() throws {
        let json = #"""
        {
          "10": {
            "success": true,
            "data": {
              "name": "Fallback",
              "is_free": false,
              "price_overview": {"initial_formatted": "$9.99", "final_formatted": "$4.99", "discount_percent": 50}
            }
          }
        }
        """#
        let details = try XCTUnwrap(StoreParsing.appDetails(Data(json.utf8), appID: 10))
        XCTAssertEqual(details.price, StorePrice(finalCents: 499, initialCents: 999,
                                                 discountPercent: 50, isFree: false))
    }

    func testAppDetailsRejectsUnsuccessfulOrMissingEntries() {
        let failed = #"{"620": {"success": false, "data": {"name": "Hidden"}}}"#
        XCTAssertNil(StoreParsing.appDetails(Data(failed.utf8), appID: 620))

        let otherApp = #"{"730": {"success": true, "data": {"name": "Counter-Strike 2"}}}"#
        XCTAssertNil(StoreParsing.appDetails(Data(otherApp.utf8), appID: 620))

        XCTAssertNil(StoreParsing.appDetails(Data("not json".utf8), appID: 620))
    }

    // MARK: DRM

    func testDRMOnlyLookupAndNoticeCleaning() throws {
        let json = #"""
        {
          "100": {
            "success": true,
            "data": {
              "drm_notice": "Requires <b>EA app</b><br/>account",
              "ext_user_account_notice": ""
            }
          }
        }
        """#
        guard case .found(let drm) = StoreParsing.drmOnly(Data(json.utf8), appID: 100) else {
            return XCTFail("expected a found result")
        }
        let notice = try XCTUnwrap(drm)
        XCTAssertFalse(notice.hasDenuvo)
        XCTAssertEqual(notice.otherDRM, ["EA app"])
        XCTAssertNil(notice.externalAccount)
        XCTAssertEqual(notice.severity, .warning)
        XCTAssertTrue(notice.isOutsideDRM)
        XCTAssertEqual(notice.badgeLabel, "EA app")
        XCTAssertEqual(notice.rawDRMNotice, "Requires EA app · account")
        XCTAssertNil(notice.rawExternalAccountNotice)
        XCTAssertEqual(notice.summaryText, "Uses 3rd-party DRM — may require separate activation or launcher software.")
        XCTAssertEqual(notice.detailText, "Requires EA app · account")
    }

    func testDRMOnlyWithNoNoticesIsFoundNil() {
        let json = #"{"100": {"success": true, "data": {"name": "Clean Game"}}}"#
        let result = StoreParsing.drmOnly(Data(json.utf8), appID: 100)
        guard case .found(let drm) = result else {
            return XCTFail("expected a found result")
        }
        XCTAssertNil(drm)
    }

    func testDRMOnlyFailureIsUnavailable() {
        let failed = #"{"100": {"success": false}}"#
        XCTAssertEqual(StoreParsing.drmOnly(Data(failed.utf8), appID: 100), .unavailable)

        let otherApp = #"{"200": {"success": true, "data": {}}}"#
        XCTAssertEqual(StoreParsing.drmOnly(Data(otherApp.utf8), appID: 100), .unavailable)

        XCTAssertEqual(StoreParsing.drmOnly(Data("not json".utf8), appID: 100), .unavailable)
    }

    func testExternalDRMAccountOnlyNotice() throws {
        let drm = try XCTUnwrap(StoreParsing.externalDRM(
            drmNotice: nil,
            externalAccountNotice: "EA account (requires linking)"))
        XCTAssertFalse(drm.hasDenuvo)
        XCTAssertTrue(drm.otherDRM.isEmpty)
        XCTAssertEqual(drm.externalAccount, "EA account")
        XCTAssertEqual(drm.severity, .info)
        XCTAssertFalse(drm.isOutsideDRM)
        XCTAssertEqual(drm.badgeLabel, "EA account")
        XCTAssertEqual(drm.summaryText, "Requires a 3rd-party account (EA account).")
        XCTAssertEqual(drm.detailText, "Account: EA account (requires linking)")
        XCTAssertTrue(drm.accessibilitySummary.hasPrefix("Requires a 3rd-party account (EA account). Details: "))

        XCTAssertNil(StoreParsing.externalDRM(drmNotice: nil, externalAccountNotice: nil))
        XCTAssertNil(StoreParsing.externalDRM(drmNotice: "   ", externalAccountNotice: "<br>"))
        XCTAssertNil(StoreParsing.externalDRM(drmNotice: "", externalAccountNotice: ""))
    }

    func testCleanNoticeAndAccountName() {
        XCTAssertEqual(StoreParsing.cleanNotice("  <b>Requires</b>  third-party   account "),
                       "Requires third-party account")
        XCTAssertEqual(StoreParsing.cleanNotice("First line<br/><br/>Second&nbsp;line"),
                       "First line · Second line")
        XCTAssertNil(StoreParsing.cleanNotice("   "))
        XCTAssertNil(StoreParsing.cleanNotice("<br>"))

        XCTAssertEqual(StoreParsing.accountName("Ubisoft Connect account (Supports Linking to Steam Account)"),
                       "Ubisoft Connect account")
        XCTAssertEqual(StoreParsing.accountName("  EA account  "), "EA account")
        XCTAssertNil(StoreParsing.accountName(" (only a note) "))
    }

    // MARK: Featured lists

    func testFeaturedSectionsParseNumericPrices() throws {
        let json = #"""
        {
          "top_sellers": {
            "items": [
              {"id": 10, "type": 0, "name": "Paid &amp; Discounted", "header_image": "https://shared.akamai.steamstatic.com/header10.jpg", "final_price": 2999, "original_price": 5999, "discount_percent": 50, "currency": "USD"},
              {"id": 20, "type": 0, "name": "Free Game", "final_price": 0, "original_price": 0, "discount_percent": 0},
              {"id": 30, "type": 0, "name": "Now Free", "final_price": 0, "original_price": 1999, "discount_percent": 100},
              {"id": 40, "type": 0, "name": "No Price"},
              {"id": 10, "type": 0, "name": "Duplicate", "final_price": 100},
              {"id": 50, "type": 1, "name": "Bundle Package", "final_price": 100},
              {"id": 60, "type": 0, "name": "   "}
            ]
          },
          "new_releases": {
            "items": [
              {"id": 70, "type": 0, "name": "New Game", "final_price": 1999, "original_price": 1999, "discount_percent": 0}
            ]
          },
          "specials": {
            "items": [
              {"id": 80, "type": 0, "name": "Special", "header_image": "http://insecure.example.com/art.jpg", "final_price": 499, "original_price": 999, "discount_percent": 50}
            ]
          },
          "unrelated": {
            "items": [
              {"id": 90, "type": 0, "name": "Ignored", "final_price": 100}
            ]
          }
        }
        """#
        let sections = StoreParsing.featuredSections(Data(json.utf8))
        XCTAssertEqual(Set(sections.keys), ["top_sellers", "new_releases", "specials"])

        let top = try XCTUnwrap(sections["top_sellers"])
        XCTAssertEqual(top.map(\.appID), [10, 20, 30, 40])

        XCTAssertEqual(top[0].name, "Paid & Discounted")
        XCTAssertNotNil(top[0].artURL)
        XCTAssertNil(top[0].rank)
        XCTAssertEqual(top[0].price, StorePrice(finalCents: 2999, initialCents: 5999,
                                                discountPercent: 50, isFree: false))
        XCTAssertEqual(top[0].price?.hasDiscount, true)

        XCTAssertEqual(top[1].price, StorePrice(finalCents: 0, initialCents: nil,
                                                discountPercent: 0, isFree: true))
        XCTAssertNil(top[1].artURL)

        XCTAssertEqual(top[2].price, StorePrice(finalCents: 0, initialCents: 1999,
                                                discountPercent: 100, isFree: true))
        XCTAssertEqual(top[2].price?.hasDiscount, true)

        XCTAssertNil(top[3].price)

        let newReleases = try XCTUnwrap(sections["new_releases"])
        XCTAssertEqual(newReleases.map(\.appID), [70])
        XCTAssertEqual(newReleases[0].price, StorePrice(finalCents: 1999, initialCents: nil,
                                                        discountPercent: 0, isFree: false))

        let specials = try XCTUnwrap(sections["specials"])
        XCTAssertEqual(specials.map(\.appID), [80])
        XCTAssertNil(specials[0].artURL)
        XCTAssertEqual(specials[0].price, StorePrice(finalCents: 499, initialCents: 999,
                                                     discountPercent: 50, isFree: false))

        XCTAssertTrue(StoreParsing.featuredSections(Data("not json".utf8)).isEmpty)
    }

    func testTrendingListsAreInPickerOrder() {
        XCTAssertEqual(TrendingList.allCases.map(\.rawValue),
                       ["Top Sellers", "Most Played", "New Releases", "Specials"])
        XCTAssertEqual(TrendingSection(list: .topSellers, games: [], hasMore: false).title, "Top Sellers")
    }

    // MARK: Store search HTML

    func testSearchResultsParseNumericPricesAndFreeRows() throws {
        let html = #"""
        <a href="https://store.steampowered.com/app/10/Paid/" class="search_result_row" data-ds-appid="10">
          <span class="title">Paid &amp; Discounted</span>
          <div class="discount_block search_discount_block" data-discount="50" data-price-final="2999">
            <div class="discount_original_price">$59.99</div>
            <div class="discount_final_price">$29.99</div>
          </div>
        </a>
        <a href="https://store.steampowered.com/app/20/Free/" class="search_result_row" data-ds-appid="20">
          <span class="title">Free To Play</span>
          <div class="discount_block search_discount_block" data-discount="0" data-price-final="0">
            <div class="discount_final_price">Free To Play</div>
          </div>
        </a>
        <a href="https://store.steampowered.com/app/30/Weekend/" class="search_result_row" data-ds-appid="30">
          <span class="title">Free Weekend</span>
          <div class="discount_final_price">Free</div>
        </a>
        <a href="https://store.steampowered.com/app/40/NoPrice/" class="search_result_row" data-ds-appid="40">
          <span class="title">No Price Row</span>
        </a>
        <a href="https://store.steampowered.com/app/10/Duplicate/" class="search_result_row" data-ds-appid="10">
          <span class="title">Duplicate Row</span>
          <div class="discount_block" data-discount="0" data-price-final="100"></div>
        </a>
        <a href="https://store.steampowered.com/app/50/Empty/" class="search_result_row" data-ds-appid="50">
          <span class="title">   </span>
          <div class="discount_block" data-discount="0" data-price-final="100"></div>
        </a>
        """#
        let payload: [String: Any] = ["results_html": html, "total_count": 123]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let parsed = try XCTUnwrap(StoreParsing.searchResults(data))

        XCTAssertEqual(parsed.total, 123)
        XCTAssertEqual(parsed.rows.map(\.appID), [10, 20, 30, 40])

        let paid = parsed.rows[0]
        XCTAssertEqual(paid.id, 10)
        XCTAssertEqual(paid.name, "Paid & Discounted")
        XCTAssertNil(paid.artURL)
        XCTAssertNil(paid.metascore)
        XCTAssertEqual(paid.price, StorePrice(finalCents: 2999, initialCents: 5999,
                                              discountPercent: 50, isFree: false))
        XCTAssertEqual(paid.price?.hasDiscount, true)

        XCTAssertEqual(parsed.rows[1].name, "Free To Play")
        XCTAssertEqual(parsed.rows[1].price, StorePrice(finalCents: 0, initialCents: nil,
                                                        discountPercent: 0, isFree: true))

        // No data-price-final, but the displayed price says Free.
        XCTAssertEqual(parsed.rows[2].name, "Free Weekend")
        XCTAssertEqual(parsed.rows[2].price, StorePrice(finalCents: 0, initialCents: nil,
                                                        discountPercent: 0, isFree: true))

        XCTAssertEqual(parsed.rows[3].name, "No Price Row")
        XCTAssertNil(parsed.rows[3].price)

        XCTAssertNil(StoreParsing.searchResults(Data("{}".utf8)))
        XCTAssertNil(StoreParsing.searchResults(Data("not json".utf8)))
    }

    // MARK: storesearch JSON

    func testStoresearchParsesJSONItems() throws {
        let json = #"""
        {
          "total": 3,
          "items": [
            {"type": "app", "id": 730, "name": "Counter-Strike 2", "tiny_image": "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/730/tiny_image.jpg", "metascore": "83", "price": {"currency": "USD", "initial": 0, "final": 0, "discount_percent": 0}},
            {"type": "app", "id": 620, "name": "Portal 2", "tiny_image": "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/620/tiny_image.jpg", "metascore": 94, "price": {"currency": "USD", "initial": 999, "final": 499, "discount_percent": 50}},
            {"type": "app", "id": 620, "name": "Portal 2 Duplicate", "price": null},
            {"type": "app", "id": 0, "name": "Bad ID", "price": null},
            {"type": "app", "id": 999, "name": "   ", "price": null},
            {"type": "app", "id": 100, "name": "No Price", "tiny_image": "http://insecure.example.com/tiny.jpg", "price": null}
          ]
        }
        """#
        let rows = try XCTUnwrap(StoreParsing.storesearch(Data(json.utf8)))
        XCTAssertEqual(rows.map(\.appID), [730, 620, 100])

        XCTAssertEqual(rows[0].name, "Counter-Strike 2")
        XCTAssertEqual(rows[0].artURL, "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/730/tiny_image.jpg")
        XCTAssertEqual(rows[0].metascore, 83)
        XCTAssertEqual(rows[0].price, StorePrice(finalCents: 0, initialCents: nil,
                                                 discountPercent: 0, isFree: true))

        XCTAssertEqual(rows[1].name, "Portal 2")
        XCTAssertNotNil(rows[1].artURL)
        XCTAssertEqual(rows[1].metascore, 94)
        XCTAssertEqual(rows[1].price, StorePrice(finalCents: 499, initialCents: 999,
                                                 discountPercent: 50, isFree: false))

        XCTAssertEqual(rows[2].name, "No Price")
        XCTAssertNil(rows[2].artURL)
        XCTAssertNil(rows[2].price)
        XCTAssertNil(rows[2].metascore)

        XCTAssertNil(StoreParsing.storesearch(Data("[]".utf8)))
        XCTAssertNil(StoreParsing.storesearch(Data(#"{"items": "nope"}"#.utf8)))
        XCTAssertNil(StoreParsing.storesearch(Data("not json".utf8)))
    }

    func testStoresearchWithoutPriceItemsReturnsEmptyList() throws {
        let json = #"{"total": 0, "items": []}"#
        let rows = try XCTUnwrap(StoreParsing.storesearch(Data(json.utf8)))
        XCTAssertTrue(rows.isEmpty)
    }

    // MARK: Most Played and tags

    func testMostPlayedRanksAreSortedAndSkipIncompleteEntries() {
        let json = #"{"response": {"ranks": [{"rank": 2, "appid": 570}, {"rank": 1, "appid": 730}, {"rank": 3}]}}"#
        XCTAssertEqual(StoreParsing.mostPlayedRanks(Data(json.utf8)),
                       [StoreParsing.Rank(rank: 1, appID: 730), StoreParsing.Rank(rank: 2, appID: 570)])
        XCTAssertTrue(StoreParsing.mostPlayedRanks(Data("{}".utf8)).isEmpty)
    }

    func testTagIDsPreferVoteWeightAndFallBackToFlatIDs() {
        let json = #"""
        {
          "response": {
            "store_items": [
              {"appid": 620, "tags": [{"tagid": 1, "weight": 5}, {"tagid": 2, "weight": 20}, {"tagid": 3, "weight": 10}]},
              {"appid": 730, "tagids": [4, 5]}
            ]
          }
        }
        """#
        XCTAssertEqual(StoreParsing.tagIDs(Data(json.utf8)), [620: [2, 3, 1], 730: [4, 5]])
        XCTAssertTrue(StoreParsing.tagIDs(Data("{}".utf8)).isEmpty)
    }

    func testTagNamesParseGetTagList() {
        let json = #"{"response": {"tags": [{"tagid": 2, "name": "Puzzle"}, {"tagid": 1, "name": "Action"}, {"tagid": 3, "name": ""}]}}"#
        XCTAssertEqual(StoreParsing.tagNames(Data(json.utf8)), [2: "Puzzle", 1: "Action"])
        XCTAssertTrue(StoreParsing.tagNames(Data("{}".utf8)).isEmpty)
    }

    // MARK: Plain text and entities

    func testPlainTextAndDecodeEntities() {
        XCTAssertEqual(
            StoreParsing.plainText("Tom &amp; Jerry &quot;Go&quot; &#39;now&#39; &#x2014;<br><b>bold</b>"),
            "Tom & Jerry \"Go\" 'now' — bold")
        XCTAssertEqual(StoreParsing.plainText("<b>Hello</b> <i>world</i>"), "Hello world")
        XCTAssertEqual(StoreParsing.plainText("  padded  "), "padded")
        XCTAssertEqual(StoreParsing.plainText(""), "")

        XCTAssertEqual(StoreParsing.decodeEntities("&amp;quot;"), "&quot;")
        XCTAssertEqual(StoreParsing.decodeEntities("A&nbsp;B &lt;tag&gt; &copy; &reg; &trade;"),
                       "A B <tag> © ® ™")
        XCTAssertEqual(StoreParsing.decodeEntities("&#x2014; &#8212;"), "— —")
        XCTAssertEqual(StoreParsing.decodeEntities("no entities"), "no entities")
    }

    func testCentsFromFormattedPrice() {
        XCTAssertEqual(StoreParsing.cents(fromFormatted: "$4.99"), 499)
        XCTAssertEqual(StoreParsing.cents(fromFormatted: "CDN$ 59.99"), 5999)
        XCTAssertEqual(StoreParsing.cents(fromFormatted: "Free"), nil)
        XCTAssertEqual(StoreParsing.cents(fromFormatted: nil), nil)
    }

    func testStorePriceHasDiscount() {
        XCTAssertTrue(StorePrice(finalCents: 499, initialCents: 999, discountPercent: 50, isFree: false).hasDiscount)
        XCTAssertFalse(StorePrice(finalCents: 999, initialCents: nil, discountPercent: 0, isFree: false).hasDiscount)
        XCTAssertFalse(StorePrice(finalCents: 0, initialCents: nil, discountPercent: 0, isFree: true).hasDiscount)
    }
}


final class SteamStorefrontPagingTests: XCTestCase {
    func testTrendingInitialPageBudgetIs150AndMaxIs600() {
        XCTAssertEqual(SteamStorefrontClient.trendingPageSize, 150)
        XCTAssertEqual(SteamStorefrontClient.searchPageSize, 25)
        XCTAssertEqual(SteamStorefrontClient.trendingMaxGames, 600)
    }

    func testTrendingSliceLoads150AndAppendsAnother150() {
        let films = (1...400).map { id in
            TrendingGame(appID: id, name: "Game \(id)", artURL: nil, price: nil, rank: nil)
        }
        let first = SteamStorefrontClient.slice(films, from: 0, count: 150, hasMoreCursor: true)
        XCTAssertEqual(first.games.count, 150)
        XCTAssertTrue(first.hasMore)
        let second = SteamStorefrontClient.slice(films, from: 150, count: 150, hasMoreCursor: true)
        XCTAssertEqual(second.games.count, 150)
        XCTAssertEqual(second.games.first?.appID, 151)
        XCTAssertTrue(second.hasMore)
    }
}
