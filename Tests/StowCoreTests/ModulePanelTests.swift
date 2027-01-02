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
                let fill = try XCTUnwrap(RGBColor(hex: panel.fill))
                for (color, least) in [(colors.text, 4.5), (colors.muted, 3)] {
                    let ink = try XCTUnwrap(RGBColor(hex: color))
                    XCTAssertGreaterThanOrEqual(
                        fill.contrast(with: ink), min(least, base.contrast(with: ink)), theme.name)
                }
            }
            XCTAssertEqual(ModulePanel(at: panels.count, colors: colors), panels[0], "The colors start over")
        }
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
