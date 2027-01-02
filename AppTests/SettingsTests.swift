import Foundation
import StowCore
import StowSampleExtension
import SwiftUI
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
            ("import markdown", "Import notes"), ("export all notes", "Export notes"), ("choose gh", "GitHub CLI location"),
            ("show data folder", "Data folder"), ("export settings", "Settings file"),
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
            ("startup", "Open at login"), ("hotkey", "Quick note shortcut"), ("desktop", "Show in menu bar"),
            ("hide", "Keep always-on-top notes visible when hiding"),
        ] {
            let found = catalog.sections(matching: SettingsQuery(word)).flatMap(\.entries).map(\.title)
            XCTAssertTrue(found.contains(title), "\(word) finds \(found)")
        }
        let ids = catalog.sections.flatMap(\.entries).map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testSettingsAsTextMoveToAnotherProfile() async throws {
        let manager = ProfileManager(dataFolder: try makeFolder(), isDemo: false, updateFetch: { [] })
        let profile = ProfileHandle(id: UUID(), manager: manager)
        let (first, second) = (try makeStore(), try makeStore())
        second.base.githubEnabled = false
        first.applyAppearance(.paper)
        first.setShowsModulePanels(true)
        first.setShowsModuleIcons(true)
        first.setHidesNotePreviews(true)
        first.setGrouping(.repository)
        first.setModuleSetting("itemCount", of: SyntheticModule.id, to: .number(7))
        first.setModule(SyntheticModule.id, on: true)
        let text = try first.settingsConfig(for: nil).encoded()

        let transfer = SettingsTransfer(store: second)
        transfer.begin(text + "always-show-profile-name = true\n", in: profile)
        XCTAssertFalse(second.hidesNotePreviews, "Opening settings changes nothing")
        XCTAssertEqual(
            transfer.preview?.changes,
            "Changes: Always show profile name: on; Hide note previews: on; Panels behind modules: on; Module icons: on; Group pull requests by: repository; Sample cards → Cards: 7; Theme."
        )
        XCTAssertNil(transfer.preview?.warning)
        await transfer.applyDraft()
        XCTAssertNil(transfer.mistake)
        XCTAssertNil(transfer.problem)
        XCTAssertFalse(transfer.isEditing)
        XCTAssertEqual(second.settingsConfig(for: nil), first.settingsConfig(for: nil))
        XCTAssertTrue(manager.alwaysShowsProfileName)
        XCTAssertFalse(second.isModuleOn(SyntheticModule.id), "Settings never turn a module on")
        XCTAssertFalse(second.base.githubEnabled)

        transfer.begin("hide-note-previews = false\nboard-title = maybe", in: profile)
        await transfer.applyDraft()
        XCTAssertNotNil(transfer.mistake)
        XCTAssertTrue(transfer.isEditing, "The editor stays open with the mistake")
        XCTAssertTrue(second.hidesNotePreviews)

        transfer.begin("hide-note-previews = false\nlater-setting = 1", in: profile)
        XCTAssertEqual(
            transfer.preview?.changes, "Changes: Hide note previews: off. Not in this Stow, so left out: later-setting.")
        XCTAssertEqual(transfer.preview?.warning, "This turns off Hide note previews.")
    }

    func testSettingsAsTextDoNotTakeAShortcutAppsUse() async throws {
        let manager = ProfileManager(dataFolder: try makeFolder(), isDemo: false, updateFetch: { [] })
        let transfer = SettingsTransfer(store: try makeStore())
        transfer.begin("quick-note-shortcut = command+C", in: ProfileHandle(id: UUID(), manager: manager))
        await transfer.applyDraft()
        XCTAssertNotNil(transfer.problem)
        XCTAssertEqual(transfer.status, "Nothing changed.")
        XCTAssertNil(manager.desktop.settings.quickNoteShortcut)
    }

    func testAShortcutNameFindsItsKey() throws {
        let space = try XCTUnwrap(ShortcutName("option+command+Space").flatMap(ShortcutRecorder.shortcut(named:)))
        XCTAssertEqual(space.title, "⌥⌘Space")
        XCTAssertEqual(space.keyCode, 49)
        let letter = try XCTUnwrap(ShortcutName("control+shift+N").flatMap(ShortcutRecorder.shortcut(named:)))
        XCTAssertEqual(ShortcutName(letter).text, "control+shift+N")
        let function = try XCTUnwrap(ShortcutName("option+F5").flatMap(ShortcutRecorder.shortcut(named:)))
        XCTAssertEqual(function.keyCode, 96)
        let digit = try XCTUnwrap(ShortcutName("option+shift+5").flatMap(ShortcutRecorder.shortcut(named:)))
        XCTAssertNotEqual(digit.keyCode, 87, "The keypad’s 5 isn’t the one")
        XCTAssertNil(ShortcutName("command+NoSuchKey").flatMap(ShortcutRecorder.shortcut(named:)))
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
        let modules = try XCTUnwrap(catalog.usableSections.first { $0.page == .modules })
        XCTAssertEqual(
            modules.entries.map(\.id), ["board.showsModulePanels", "board.showsModuleIcons"],
            "They come before the modules")
        XCTAssertFalse(store.base.boardLayout.showsModulePanels || store.base.boardLayout.showsModuleIcons)
    }

    func testASwitchFollowsItsSettingAndActsOnlyWhenClicked() async throws {
        let model = SwitchModel()
        let (host, control) = try await showSwitch(SwitchHost(model: model), id: "synthetic.switch")
        XCTAssertEqual(control.accessibilityLabel(), "Synthetic switch")
        XCTAssertEqual(control.state, .off)

        model.isOn = true
        let follows = await waitUntil(host) { control.state == .on }
        XCTAssertTrue(follows, "It follows a change made elsewhere")
        XCTAssertEqual(model.clicks, [], "Following a change isn't a click")

        control.performClick(nil)
        let turnsOff = await waitUntil(host) { control.state == .off }
        XCTAssertTrue(turnsOff)
        XCTAssertEqual(model.clicks, [false])
        XCTAssertFalse(model.isOn)

        model.refuses = true
        await pause(host)
        control.performClick(nil)
        let goesBack = await waitUntil(host) { control.state == .off }
        XCTAssertTrue(goesBack, "A refused change puts the switch back")
        XCTAssertEqual(model.clicks, [false, true])

        model.isDisabled = true
        let turnsGray = await waitUntil(host) { !control.isEnabled }
        XCTAssertTrue(turnsGray)
    }

    func testTheGitHubSwitchFollowsAndChangesTheStore() async throws {
        let store = try makeStore()
        store.setModule(GitHubModuleID.module, on: false)
        let entry = try XCTUnwrap(catalog(store).sections.flatMap(\.entries).first { $0.id == GitHubModuleID.module })
        let (host, control) = try await showSwitch(EntryHost(entry: entry), id: entry.id)
        XCTAssertEqual(control.state, .off)

        store.setModule(GitHubModuleID.module, on: true)
        let follows = await waitUntil(host) { control.state == .on }
        XCTAssertTrue(follows, "It follows GitHub turned on elsewhere")

        control.performClick(nil)
        XCTAssertFalse(store.isModuleOn(GitHubModuleID.module))
        let turnsOff = await waitUntil(host) { control.state == .off }
        XCTAssertTrue(turnsOff)
    }

    /// `view` in a window that stays out of sight, and the switch in it.
    private func showSwitch(_ view: some View, id: String) async throws -> (host: NSView, control: NSSwitch) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 120), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { @MainActor in window.close() }
        let host = NSHostingView(rootView: view)
        window.contentView = host
        var control: NSSwitch?
        _ = await waitUntil(host) {
            control = Self.switches(in: host).first { $0.accessibilityIdentifier() == id }
            return control != nil
        }
        return (host, try XCTUnwrap(control))
    }

    private static func switches(in view: NSView) -> [NSSwitch] {
        (view as? NSSwitch).map { [$0] } ?? view.subviews.flatMap { switches(in: $0) }
    }

    private func pause(_ host: NSView) async {
        try? await Task.sleep(for: .milliseconds(20))
        host.layoutSubtreeIfNeeded()
    }

    private func waitUntil(_ host: NSView, _ predicate: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if predicate() { return true }
            await pause(host)
        }
        return predicate()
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

@MainActor @Observable private final class SwitchModel {
    var isOn = false
    var refuses = false
    var isDisabled = false
    var clicks: [Bool] = []
}

/// A switch whose action captures the model's `refuses`, so an old action would show.
private struct SwitchHost: View {
    let model: SwitchModel
    var body: some View {
        SettingsToggle("Synthetic switch", identifier: "synthetic.switch", isSwitch: true, isOn: model.isOn) {
            [refuses = model.refuses] value in
            model.clicks.append(value)
            if !refuses { model.isOn = value }
        }.disabled(model.isDisabled)
    }
}

/// Reads the entry in a view's body, as the settings list does.
private struct EntryHost: View {
    let entry: SettingsEntry
    var body: some View { entry.row() }
}
