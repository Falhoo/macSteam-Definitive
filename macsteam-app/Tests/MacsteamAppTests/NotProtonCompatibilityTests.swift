// The Compatibility page reads NotProton's own row declarations, so the parsing is
// checked against real declaration text rather than a shape invented here.
import XCTest
@testable import MacsteamApp

final class NotProtonCompatibilityTests: XCTestCase {

    private let declaration = """
        [NOTPROTON_ENV_D3DM_MAX_FPS]
        label = Frame rate cap
        group = MacGameFix / Performance
        description = Caps the game's refresh rate.
        type = choice
        default = 0
        choice = 0 = No limit (60 Hz)
        choice = 45 = 30 fps
        tools = notproton-fex*

        [NOTPROTON_ENV_WINEMSYNC]
        label = Synchronous Wine
        group = NotProton
        [NOTPROTON_MGF_CONTROLS]
        label = A plugin row, not an option
        """

    func testRowsComeFromTheDeclarations() {
        let rows = NotProtonCompatibility.parse(declaration)
        XCTAssertEqual(rows.map(\.variable), ["D3DM_MAX_FPS", "WINEMSYNC"])
        XCTAssertEqual(rows[0].label, "Frame rate cap")
        XCTAssertEqual(rows[0].group, "MacGameFix / Performance")
        XCTAssertEqual(rows[0].defaultValue, "0")
        XCTAssertEqual(rows[0].kind,
                       .choice([.init(value: "0", label: "No limit (60 Hz)"),
                                .init(value: "45", label: "30 fps")]))
        // A row with no choices is a switch, not a menu.
        XCTAssertEqual(rows[1].kind, .toggle)
        // The plugin row (no NOTPROTON_ENV_ prefix) is not an option.
        XCTAssertFalse(rows.contains { $0.label == "A plugin row, not an option" })
    }

    func testGroupingKeepsFileOrder() {
        let rows = NotProtonCompatibility.parse(declaration)
        let groups = NotProtonCompatibility.grouped(rows).map(\.group)
        XCTAssertEqual(groups, ["MacGameFix / Performance", "NotProton"])
    }

    func testWritingKeepsTheRestOfTheOptions() {
        var options = "CX_GRAPHICS_BACKEND=d3dmetal %command% -windowed"
        options = NotProtonCompatibility.applying("45", to: "D3DM_MAX_FPS", in: options)
        XCTAssertEqual(options, "D3DM_MAX_FPS=45 CX_GRAPHICS_BACKEND=d3dmetal %command% -windowed")

        // Setting it again replaces the value instead of adding a second one.
        options = NotProtonCompatibility.applying("60", to: "D3DM_MAX_FPS", in: options)
        XCTAssertEqual(options,
                       "D3DM_MAX_FPS=60 CX_GRAPHICS_BACKEND=d3dmetal %command% -windowed")

        // Clearing it removes only this variable.
        options = NotProtonCompatibility.applying(nil, to: "D3DM_MAX_FPS", in: options)
        XCTAssertEqual(options, "CX_GRAPHICS_BACKEND=d3dmetal %command% -windowed")

        // `%command%` is never lost, even from an empty line.
        XCTAssertEqual(NotProtonCompatibility.applying("1", to: "WINEMSYNC", in: ""),
                       "WINEMSYNC=1 %command%")
    }

    func testValueFallsBackToTheDefault() {
        let row = NotProtonCompatibility.Row(
            id: "NOTPROTON_ENV_X", variable: "X", label: "X", group: "G", detail: nil,
            kind: .toggle, defaultValue: "1", apps: [])
        // A game Steam has never written settings for: the default, not a crash.
        XCTAssertEqual(NotProtonCompatibility.value(of: row, appID: 4_949_040), "1")
        XCTAssertFalse(NotProtonCompatibility.isSet(row: row, appID: 4_949_040))
    }

    func testOnlineFixLaunchOptionsMergeOverridesAndKeepArguments() {
        let options = LaunchOptions.mergingEnvironment(
            "WINEDLLOVERRIDES",
            entries: ["OnlineFix64=n", "SteamOverlay64=n", "winmm=n,b", "dnet=n",
                      "steam_api64=n", "winhttp=n,b"],
            into: "NOTPROTON_MGF_GAME_FIX=1 WINEDLLOVERRIDES=onlinefix64.dll=n;steam_api64.dll=n %command% -windowed")
        XCTAssertEqual(options,
                       "NOTPROTON_MGF_GAME_FIX=1 WINEDLLOVERRIDES=\"OnlineFix64=n;SteamOverlay64=n;winmm=n,b;dnet=n;steam_api64=n;winhttp=n,b\" %command% -windowed")
    }

    func testOnlineFixLaunchOptionsPreserveCustomOverridesAndCommands() {
        let options = LaunchOptions.mergingEnvironment(
            "WINEDLLOVERRIDES",
            entries: ["OnlineFix64=n", "SteamOverlay64=n", "winmm=n,b", "dnet=n",
                      "steam_api64=n", "winhttp=n,b"],
            into: "D3DM_MAX_FPS=60 WINEDLLOVERRIDES=\"d3d9=n,b;winmm=n,b;custom=n\" %command% -windowed --custom \"some arg\"")
        XCTAssertEqual(options,
                       "D3DM_MAX_FPS=60 WINEDLLOVERRIDES=\"d3d9=n,b;custom=n;OnlineFix64=n;SteamOverlay64=n;winmm=n,b;dnet=n;steam_api64=n;winhttp=n,b\" %command% -windowed --custom \"some arg\"")
    }

    func testOnlineFixLaunchOptionsClearLeavesNoBareCommandAndKeepsOtherSettings() {
        let entries = ["OnlineFix64=n", "SteamOverlay64=n", "winmm=n,b", "dnet=n",
                       "steam_api64=n", "winhttp=n,b"]
        XCTAssertEqual(
            LaunchOptions.clearingEnvironment(
                "WINEDLLOVERRIDES", entries: entries,
                from: "WINEDLLOVERRIDES=\"OnlineFix64=n;SteamOverlay64=n;winmm=n,b;dnet=n;steam_api64=n;winhttp=n,b\" %command%"),
            "")
        XCTAssertEqual(
            LaunchOptions.clearingEnvironment(
                "WINEDLLOVERRIDES", entries: entries,
                from: "NOTPROTON_MGF_GAME_FIX=1 WINEDLLOVERRIDES=\"OnlineFix64=n;SteamOverlay64=n;winmm=n,b;dnet=n;steam_api64=n;winhttp=n,b\" %command% -windowed"),
            "NOTPROTON_MGF_GAME_FIX=1 %command% -windowed")
    }
}
