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
        XCTAssertEqual(rows.map(\.variable), ["D3DM_MAX_FPS", "WINEMSYNC", "NOTPROTON_MGF_CONTROLS"])
        XCTAssertEqual(rows[0].label, "Frame rate cap")
        XCTAssertEqual(rows[0].group, "MacGameFix / Performance")
        XCTAssertEqual(rows[0].defaultValue, "0")
        XCTAssertEqual(rows[0].kind,
                       .choice([.init(value: "0", label: "No limit (60 Hz)"),
                                .init(value: "45", label: "30 fps")]))
        // A row with no choices is a switch, not a menu.
        XCTAssertEqual(rows[1].kind, .toggle)
        // A plugin row without the NOTPROTON_ENV_ prefix is a switch of its own: it is
        // written under its full id in the launch options.
        XCTAssertEqual(rows[2].kind, .toggle)
        XCTAssertEqual(rows[2].group, "NotProton")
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

    func testFeatureSwitchUsesItsOwnIdAndOnValue() {
        let rows = NotProtonCompatibility.parse("""
            [NOTPROTON_MGF_DXR_OFF]
            label = Ray tracing off (MacGameFix)
            on = yes
            env = D3DM_SUPPORT_DXR=0
            """)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].variable, "NOTPROTON_MGF_DXR_OFF")
        XCTAssertEqual(rows[0].kind, .toggle)
        XCTAssertEqual(rows[0].onValue, "yes")
        XCTAssertEqual(rows[0].defaultValue, "0")

        // `env =` rows do not make a choice row.
        let options = NotProtonCompatibility.applying(rows[0].onValue, to: rows[0].variable, in: "%command%")
        XCTAssertEqual(options, "NOTPROTON_MGF_DXR_OFF=yes %command%")
    }

    func testDescriptionsAndNeededForRowsParse() {
        let rows = NotProtonCompatibility.parse("""
            [NOTPROTON_MGF_PROFILE]
            label = Profile
            needed_for = 105600 Terraria
            improves = 3241660 R.E.P.O.
            """)
        XCTAssertEqual(rows[0].apps, [105600, 3241660])
    }

    func testValueFallsBackToTheDefault() {
        let row = NotProtonCompatibility.Row(
            id: "NOTPROTON_ENV_X", variable: "X", label: "X", group: "G", detail: nil,
            kind: .toggle, defaultValue: "1", apps: [])
        // A game Steam has never written settings for: the default, not a crash.
        XCTAssertEqual(NotProtonCompatibility.value(of: row, appID: 4_949_040), "1")
        XCTAssertFalse(NotProtonCompatibility.isSet(row: row, appID: 4_949_040))
    }
}
