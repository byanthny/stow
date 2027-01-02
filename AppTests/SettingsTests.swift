import Foundation
import StowCore
import StowSampleExtension
import XCTest

@testable import Stow

/// The settings the page lists and what their controls change, on synthetic state in temporary folders.
@MainActor
final class SettingsTests: XCTestCase {
    func testEveryEntryAndSectionHasItsOwnID() throws {
        let store = try makeStore()
        let sections = catalog(store).sections
        let entries = sections.flatMap(\.entries)
        XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
        XCTAssertEqual(Set(sections.map(\.id)).count, sections.count)
        for module in store.optionalModules {
            XCTAssertTrue(entries.contains { $0.id == module.id }, "\(module.name) has a switch")
        }
    }

    func testEverydayWordsFindASetting() throws {
        let catalog = catalog(try makeStore())
        func found(_ text: String) -> [String] {
            catalog.sections(matching: SettingsQuery(text)).flatMap(\.entries).map(\.title)
        }
        for (word, title) in [
            ("dark", "Theme preset"), ("light", "Theme preset"), ("password", "Secure notes"),
            ("blur", "Hide note previews"), ("organization", "Group pull requests by"),
            ("repository", "Group pull requests by"), ("restore", "Dismissed pull requests"),
            ("privacy secure", "Secure notes"), ("show pull requests", "GitHub"),
        ] {
            XCTAssertTrue(found(word).contains(title), "\(word) finds \(found(word))")
        }
        XCTAssertEqual(found("no such setting"), [])
    }

    func testEverydayWordsFindDesktopAndProfileSettings() async throws {
        let manager = ProfileManager(dataFolder: try makeFolder(), isDemo: false, updateFetch: { [] })
        _ = try await manager.createProfile(name: "Work", color: "#336699")
        let profile = try await manager.createProfile(name: "Home", color: "#669933")
        let store = try makeStore()
        let catalog = SettingsCatalog(
            store: store, profile: ProfileHandle(id: profile.id, manager: manager), state: SettingsState(store: store))
        for (word, title) in [
            ("startup", "Open at login"), ("hotkey", "Quick note shortcut"),
            ("hide", "Keep always-on-top notes visible when hiding"),
        ] {
            let found = catalog.sections(matching: SettingsQuery(word)).flatMap(\.entries).map(\.title)
            XCTAssertTrue(found.contains(title), "\(word) finds \(found)")
        }
        let ids = catalog.sections.flatMap(\.entries).map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testASettingFoundWhileItsModuleIsOffStaysWhenItTurnsOn() throws {
        let store = try makeStore()
        let catalog = catalog(store)
        store.setModule(GitHubModuleID.module, on: false)
        let query = SettingsQuery("merged")
        let off = catalog.sections(matching: query).flatMap(\.entries).map(\.id)
        XCTAssertTrue(off.contains("board.terminalCardKeepTime"))
        XCTAssertFalse(catalog.usableSections.flatMap(\.entries).contains { $0.id == "board.terminalCardKeepTime" })
        store.setModule(GitHubModuleID.module, on: true)
        store.setTerminalCardKeepTime(.week)
        XCTAssertEqual(catalog.sections(matching: query).flatMap(\.entries).map(\.id), off)
        XCTAssertTrue(catalog.usableSections.flatMap(\.entries).contains { $0.id == "board.terminalCardKeepTime" })
    }

    func testAModuleKeepsASettingChangedInSettingsWhileItIsOff() throws {
        let store = try makeStore()
        let id = SyntheticModule.id
        let count = ModuleSettingValue(store: store, moduleID: id, settingID: "itemCount").number
        store.setModule(id, on: true)
        count.wrappedValue = 7
        store.setModule(id, on: false)
        XCTAssertEqual(count.wrappedValue, 7)
        store.setModule(id, on: true)
        XCTAssertEqual(count.wrappedValue, 7)
        XCTAssertEqual(store.moduleSetting("itemCount", of: id), .number(7))
    }

    func testGroupingPullRequestsIsOneChoice() throws {
        let store = try makeStore()
        XCTAssertEqual(store.grouping, .nothing)
        store.setGrouping(.organization)
        XCTAssertTrue(store.base.boardLayout.groupByOwner)
        store.setGrouping(.repository)
        XCTAssertTrue(store.base.boardLayout.groupByRepository)
        XCTAssertFalse(store.base.boardLayout.groupByOwner)
        store.base.boardLayout.groupByOwner = true
        XCTAssertEqual(store.grouping, .repository, "The board groups by repository when a file has both")
        store.setGrouping(.nothing)
        XCTAssertEqual(store.base.boardLayout, BoardLayout())
    }

    func testSearchFindsTheSwitchesThatTellModulesApart() throws {
        let store = try makeStore()
        let catalog = catalog(store)
        for (word, id) in [("panel", "board.showsModulePanels"), ("icon", "board.showsModuleIcons")] {
            let found = catalog.sections(matching: SettingsQuery(word)).flatMap(\.entries).map(\.id)
            XCTAssertTrue(found.contains(id), "\(word) finds \(found)")
        }
        let board = try XCTUnwrap(catalog.usableSections.first { $0.page == .board })
        XCTAssertEqual(
            board.entries.map(\.id),
            ["board.showsTitle", "board.visibleCards", "board.showsModulePanels", "board.showsModuleIcons"])
        XCTAssertFalse(store.base.boardLayout.showsModulePanels || store.base.boardLayout.showsModuleIcons)
    }

    private func makeStore() throws -> AppStore {
        let state = try makeFolder().appendingPathComponent("state.json")
        return AppStore(stateURL: state, isDemo: true, accessoryProviders: [])
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func catalog(_ store: AppStore) -> SettingsCatalog {
        SettingsCatalog(
            store: store, profile: ProfileHandle(id: UUID(), manager: nil), state: SettingsState(store: store))
    }
}
