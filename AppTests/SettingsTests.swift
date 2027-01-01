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

    private func makeStore() throws -> AppStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return AppStore(stateURL: folder.appendingPathComponent("state.json"), isDemo: true, accessoryProviders: [])
    }

    private func catalog(_ store: AppStore) -> SettingsCatalog {
        SettingsCatalog(
            store: store, profile: ProfileHandle(id: UUID(), manager: nil), state: SettingsState(store: store))
    }
}
