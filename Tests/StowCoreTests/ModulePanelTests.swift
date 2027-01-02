import Foundation
import XCTest

@testable import StowCore

/// How modules are told apart: their panels, their icons, and windows of their own.
final class ModulePanelTests: XCTestCase {
    func testPanelsDifferFromTheBoardAndEachOtherAndKeepTextReadable() throws {
        for theme in [AppearanceSettings.default, .graphite, .paper] {
            let colors = theme.colors
            let base = try XCTUnwrap(RGBColor(hex: colors.background))
            let panels = ModulePanel.hues.indices.map { ModulePanel(at: $0, colors: colors) }
            XCTAssertEqual(Set(panels.map(\.fill)).count, panels.count, theme.name)
            for panel in panels {
                XCTAssertNotEqual(panel.fill, base.hex, theme.name)
                XCTAssertNotEqual(panel.fill, panel.edge, theme.name)
                XCTAssertEqual(
                    Set([panel.fill, panel.card, panel.note, colors.surface, colors.note]).count, 5, theme.name)
                for (drawn, plain) in [
                    (panel.fill, colors.background), (panel.card, colors.surface), (panel.note, colors.note),
                ] {
                    let (drawn, plain) = (try XCTUnwrap(RGBColor(hex: drawn)), try XCTUnwrap(RGBColor(hex: plain)))
                    for (color, least) in [(colors.text, 4.5), (colors.muted, 3)] {
                        let ink = try XCTUnwrap(RGBColor(hex: color))
                        XCTAssertGreaterThanOrEqual(
                            drawn.contrast(with: ink), min(least, plain.contrast(with: ink)), theme.name)
                    }
                }
            }
            XCTAssertEqual(ModulePanel(at: panels.count, colors: colors), panels[0], "The colors start over")
        }
    }

    func testChosenColorsAreKeptAndTheRestFollowsThem() throws {
        let colors = AppearanceColors()
        let plain = ModulePanel(at: 0, colors: colors)
        let green = ModulePanel(at: 0, colors: colors, chosen: ModuleColors(panel: "#10301F"))
        XCTAssertEqual(green.fill, "#10301F")
        for color in [green.card, green.note] {
            let mixed = try XCTUnwrap(RGBColor(hex: color))
            XCTAssertTrue(mixed.green > mixed.red && mixed.green > mixed.blue, "Cards follow their panel's color")
        }
        let cards = ModulePanel(at: 0, colors: colors, chosen: ModuleColors(cards: "#3A2030"))
        XCTAssertEqual(cards.card, "#3A2030")
        XCTAssertEqual([cards.fill, cards.edge], [plain.fill, plain.edge], "Card colors leave the panel alone")
        // A light panel on a dark theme never makes its cards unreadable.
        let light = ModulePanel(at: 0, colors: colors, chosen: ModuleColors(panel: "#DDEBFF"))
        let text = try XCTUnwrap(RGBColor(hex: colors.text))
        for color in [light.card, light.note] {
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(RGBColor(hex: color)).contrast(with: text), 4.5)
        }
    }

    func testModuleColorsTravelWithTheThemeAndUnsetOnesWriteNothing() throws {
        var theme = AppearanceSettings.graphite
        XCTAssertFalse(String(decoding: try theme.encodedTheme(), as: UTF8.self).contains("moduleColors"))
        theme.moduleColors["org.example.two"] = ModuleColors(panel: "#102A40", cards: "#1B3550")
        theme.moduleColors["org.example.one"] = ModuleColors(cards: "#3A2030")
        theme.moduleColors["org.example.none"] = ModuleColors()
        XCTAssertEqual(theme.moduleColors.keys.sorted(), ["org.example.one", "org.example.two"])
        XCTAssertEqual(try AppearanceSettings.decodeTheme(theme.encodedTheme()), theme)
        let config = try theme.encodedConfig()
        XCTAssertEqual(
            config,
            """
            preset = graphite
            cards.org.example.one = #3A2030
            panel.org.example.two = #102A40
            cards.org.example.two = #1B3550

            """)
        XCTAssertEqual(try AppearanceSettings.decodeConfig(config), theme)
        for line in ["panel.org.example.one = blue", "panel. = #102A40", "edge.org.example.one = #102A40"] {
            XCTAssertThrowsError(try AppearanceSettings.decodeConfig(line), line)
        }
        theme.moduleColors = [:]
        XCTAssertEqual(theme, .graphite)
    }

    func testPanelsAndIconsAreOffUntilAskedForAndDecodeLeniently() throws {
        var layout = BoardLayout()
        XCTAssertFalse(layout.showsModulePanels || layout.showsModuleIcons)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(layout), as: UTF8.self).contains("showsModule"))
        layout.showsModulePanels = true
        layout.showsModuleIcons = true
        XCTAssertEqual(try JSONDecoder().decode(BoardLayout.self, from: JSONEncoder().encode(layout)), layout)
        let unreadable = #"{"showsModulePanels":"yes","showsModuleIcons":3,"visiblePullRequests":5}"#
        let decoded = try JSONDecoder().decode(BoardLayout.self, from: Data(unreadable.utf8))
        XCTAssertFalse(decoded.showsModulePanels || decoded.showsModuleIcons)
        XCTAssertEqual(decoded.visiblePullRequests, 5, "The rest of the layout still reads")
    }

    func testModuleWindowsRoundTripAndUnreadableOnesReadAsNone() throws {
        var state = AppState()
        func object(_ state: AppState) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        }
        XCTAssertNil(try object(state)["moduleWindows"], "No key is written while there are none")
        state.moduleWindows = [
            "org.example.one": ModuleWindow(isOpen: true, frame: WindowFrame(x: 1, y: 2, width: 300, height: 400)),
            "org.example.two": ModuleWindow(isAlwaysOnTop: false),
        ]
        let decoded = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.moduleWindows, state.moduleWindows)
        var changed = try object(state)
        changed["moduleWindows"] = ["org.example.one": "open"]
        let unreadable = try JSONDecoder().decode(
            AppState.self, from: JSONSerialization.data(withJSONObject: changed))
        XCTAssertEqual(unreadable.moduleWindows, [:])
    }
}
