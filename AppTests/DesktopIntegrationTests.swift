import AppKit
import ServiceManagement
import StowCore
import XCTest

@testable import Stow

@MainActor
final class DesktopIntegrationTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private let shortcut = Shortcut(keyCode: 45, modifiers: [.option, .command], key: "N")!

    func testTheMenuBarItemAndShortcutStayOffUntilTurnedOnAndAreSaved() async throws {
        let (desktop, login, hotKey, menuBar) = make()
        desktop.start(with: DesktopSettings())
        XCTAssertEqual(menuBar.shown, [false])
        XCTAssertTrue(hotKey.registered.isEmpty)
        XCTAssertTrue(login.calls.isEmpty, "Nothing touches Login Items until asked")

        await desktop.setShowsMenuBarItem(true)
        await desktop.setQuickNoteShortcut(shortcut)
        XCTAssertEqual(menuBar.shown.last, true)
        XCTAssertEqual(hotKey.registered, [shortcut])
        let saved = try await ProfileCatalog(dataFolder: root).load().index.desktop
        XCTAssertTrue(saved.showsMenuBarItem)
        XCTAssertEqual(saved.quickNoteShortcut, shortcut)

        // Saved settings come back at the next launch.
        let (next, _, nextHotKey, nextMenuBar) = make()
        next.start(with: saved)
        XCTAssertEqual(nextMenuBar.shown, [true])
        XCTAssertEqual(nextHotKey.registered, [shortcut])

        await desktop.setQuickNoteShortcut(nil)
        XCTAssertEqual(hotKey.unregisters, 1)
        let cleared = try await ProfileCatalog(dataFolder: root).load().index.desktop
        XCTAssertNil(cleared.quickNoteShortcut)
    }

    func testARefusedShortcutIsNotKeptAndThePreviousOneStays() async throws {
        let (desktop, _, hotKey, _) = make()
        desktop.start(with: DesktopSettings())
        await desktop.setQuickNoteShortcut(shortcut)
        let taken = Shortcut(keyCode: 49, modifiers: [.command], key: "Space")!
        hotKey.refused = [taken]

        await desktop.setQuickNoteShortcut(taken)

        XCTAssertEqual(desktop.settings.quickNoteShortcut, shortcut)
        XCTAssertEqual(hotKey.registered.last, shortcut, "The previous shortcut is registered again")
        XCTAssertEqual(desktop.problem?.contains("⌘Space"), true)
        let saved = try await ProfileCatalog(dataFolder: root).load().index.desktop
        XCTAssertEqual(saved.quickNoteShortcut, shortcut)
    }

    func testOpenAtLoginFollowsLoginItemsAndSaysWhyItFailed() {
        let (desktop, login, _, _) = make()
        XCTAssertFalse(desktop.opensAtLogin)
        desktop.setOpensAtLogin(true)
        XCTAssertEqual(login.calls, ["register"])
        XCTAssertTrue(desktop.opensAtLogin)
        XCTAssertNil(desktop.problem)

        login.failure = NSError(domain: "Synthetic", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not allowed."])
        desktop.setOpensAtLogin(false)
        XCTAssertTrue(desktop.opensAtLogin, "A refused change keeps what Login Items say")
        XCTAssertEqual(desktop.problem?.contains("Not allowed."), true)
        XCTAssertEqual(desktop.problem?.contains("Login Items"), true)

        login.failure = nil
        login.next = .requiresApproval
        desktop.setOpensAtLogin(true)
        XCTAssertTrue(desktop.loginNeedsApproval)
        XCTAssertFalse(desktop.opensAtLogin)
    }

    func testTheQuickNoteAndMenuOpenNotesInTheActiveProfile() async throws {
        let app = AppDelegate()
        await app.prepare(stateURL: root.appendingPathComponent("state.json"), isDemo: false)
        defer { for session in app.manager?.sessions.values.map({ $0 }) ?? [] { session.stop() } }
        let manager = try XCTUnwrap(app.manager)
        let store = try XCTUnwrap(app.store)
        let older = store.addNote("Synthetic older note")
        store.addNote("Synthetic newer note")
        let before = Set(store.notes.map(\.id))

        manager.desktop.newQuickNote()

        let quick = try XCTUnwrap(store.notes.first { !before.contains($0.id) })
        XCTAssertTrue(quick.isDetached)
        XCTAssertNotNil(app.noteWindows[quick.id], "The quick note opens in its own window")
        XCTAssertEqual(store.focusNoteID, quick.id)

        manager.activeSession?.openNote(older)
        XCTAssertEqual(store.focusNoteID, older)
        XCTAssertTrue(store.isNoteExpanded(older))
    }

    private func make() -> (DesktopController, FakeLoginItem, FakeHotKey, FakeMenuBar) {
        let login = FakeLoginItem()
        let hotKey = FakeHotKey()
        let menuBar = FakeMenuBar()
        let desktop = DesktopController(
            catalog: ProfileCatalog(dataFolder: root), loginItem: login, hotKey: hotKey, menuBar: menuBar)
        return (desktop, login, hotKey, menuBar)
    }
}

@MainActor private final class FakeLoginItem: LoginItem {
    var status: SMAppService.Status = .notRegistered
    var next: SMAppService.Status?
    var failure: Error?
    var calls: [String] = []

    func register() throws {
        calls.append("register")
        if let failure { throw failure }
        status = next ?? .enabled
    }

    func unregister() throws {
        calls.append("unregister")
        if let failure { throw failure }
        status = .notRegistered
    }

    func openSettings() { calls.append("openSettings") }
}

@MainActor private final class FakeHotKey: HotKeyRegistrar {
    var registered: [Shortcut] = []
    var refused: [Shortcut] = []
    var unregisters = 0

    func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void) -> Bool {
        guard !refused.contains(shortcut) else { return false }
        registered.append(shortcut)
        return true
    }

    func unregister() { unregisters += 1 }
}

@MainActor private final class FakeMenuBar: MenuBarPresenter {
    var shown: [Bool] = []
    func setShown(_ shown: Bool, menu: @escaping @MainActor () -> [MenuBarEntry]) { self.shown.append(shown) }
}
