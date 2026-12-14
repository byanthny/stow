import Foundation
import XCTest

@testable import StowCore

final class DesktopTests: XCTestCase {
    func testDesktopSettingsAreOffUntilTurnedOn() throws {
        XCTAssertEqual(ProfileIndex().desktop, DesktopSettings())
        XCTAssertFalse(DesktopSettings().showsMenuBarItem)
        XCTAssertNil(DesktopSettings().quickNoteShortcut)
        let older = try ProfileIndex.decode(Data(#"{"schemaVersion":1,"order":[]}"#.utf8))
        XCTAssertEqual(older.desktop, DesktopSettings())
    }

    func testDesktopSettingsRoundTripThroughTheIndex() throws {
        var index = ProfileIndex()
        index.desktop.showsMenuBarItem = true
        index.desktop.quickNoteShortcut = Shortcut(keyCode: 45, modifiers: [.option, .command], key: "N")
        XCTAssertEqual(try ProfileIndex.decode(JSONEncoder().encode(index)).desktop, index.desktop)
    }

    func testDamagedDesktopSettingsReadAsOffAndKeepTheIndex() throws {
        let damaged = try ProfileIndex.decode(
            Data(
                #"""
                {"schemaVersion":1,"alwaysShowProfileName":true,"desktop":{"showsMenuBarItem":"yes",
                "quickNoteShortcut":{"keyCode":45,"modifiers":0,"key":"N"}}}
                """#.utf8))
        XCTAssertTrue(damaged.alwaysShowProfileName)
        XCTAssertEqual(damaged.desktop, DesktopSettings(), "A shortcut without a modifier never loads")
        let wrongShape = try ProfileIndex.decode(Data(#"{"schemaVersion":1,"desktop":[]}"#.utf8))
        XCTAssertEqual(wrongShape.desktop, DesktopSettings())
        let kept = try ProfileIndex.decode(
            Data(
                #"""
                {"schemaVersion":1,"desktop":{"showsMenuBarItem":true,"quickNoteShortcut":{"keyCode":999}}}
                """#.utf8))
        XCTAssertTrue(kept.desktop.showsMenuBarItem, "A bad shortcut drops only the shortcut")
        XCTAssertNil(kept.desktop.quickNoteShortcut)
    }

    func testAShortcutNeedsCommandOptionOrControl() {
        XCTAssertNil(Shortcut(keyCode: 45, modifiers: [], key: "N"))
        XCTAssertNil(Shortcut(keyCode: 45, modifiers: [.shift], key: "N"))
        XCTAssertNil(Shortcut(keyCode: 45, modifiers: [.command], key: ""))
        XCTAssertNil(Shortcut(keyCode: 45, modifiers: [.command], key: "\u{7}"))
        XCTAssertNil(Shortcut(keyCode: 200, modifiers: [.command], key: "N"))
        XCTAssertNil(Shortcut(keyCode: 45, modifiers: Shortcut.Modifiers(rawValue: 1 << 9), key: "N"))
        XCTAssertNotNil(Shortcut(keyCode: 45, modifiers: [.control], key: "N"))
    }

    func testAShortcutsTitleListsModifiersAsMenusDo() {
        let all = Shortcut(keyCode: 49, modifiers: [.command, .shift, .option, .control], key: "Space")
        XCTAssertEqual(all?.title, "⌃⌥⇧⌘Space")
        XCTAssertEqual(Shortcut(keyCode: 45, modifiers: [.option, .command], key: "N")?.title, "⌥⌘N")
    }

    func testDesktopSettingsPersistThroughOtherIndexWrites() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("state.json"))
        let catalog = ProfileCatalog(dataFolder: root)
        try await catalog.setDesktopSettings(DesktopSettings())
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: root.appendingPathComponent(ProfileIndex.filename).path),
            "Unchanged settings write no index")
        var settings = DesktopSettings()
        settings.showsMenuBarItem = true
        settings.quickNoteShortcut = Shortcut(keyCode: 45, modifiers: [.option, .command], key: "N")
        try await catalog.setDesktopSettings(settings)
        try await catalog.setAlwaysShowProfileName(true)
        let saved = try await catalog.load().index
        XCTAssertEqual(saved.desktop, settings)
        XCTAssertTrue(saved.alwaysShowProfileName)
    }
}
