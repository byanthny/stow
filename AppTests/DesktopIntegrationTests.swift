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

    func testAShortcutEveryAppUsesIsNotRecorded() throws {
        let copy = try XCTUnwrap(Shortcut(keyCode: 8, modifiers: .command, key: "C"))
        XCTAssertNotNil(ShortcutRecorder.advice(for: copy))
        for modifiers in [[.command, .shift], [.command, .option], .control, .option] as [Shortcut.Modifiers] {
            let other = try XCTUnwrap(Shortcut(keyCode: 8, modifiers: modifiers, key: "C"))
            XCTAssertNil(ShortcutRecorder.advice(for: other))
        }
    }

    func testKeysWithoutACharacterAreNamed() throws {
        func record(_ code: UInt16, _ characters: String) throws -> Shortcut? {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0, windowNumber: 0,
                    context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                    keyCode: code))
            return ShortcutRecorder.shortcut(from: event)
        }
        XCTAssertEqual(try record(115, "\u{F729}")?.title, "⌥⌘Home")
        XCTAssertEqual(try record(76, "\u{3}")?.title, "⌥⌘Enter")
        XCTAssertNil(try record(127, "\u{F8FF}"), "A key with only a private character has no name to show")
    }

    func testTheNoteMenuStepsThroughNotesAndActsOnTheOpenOne() async throws {
        let app = AppDelegate()
        await app.prepare(stateURL: root.appendingPathComponent("state.json"), isDemo: false)
        defer { for session in app.manager?.sessions.values.map({ $0 }) ?? [] { session.stop() } }
        let store = try XCTUnwrap(app.store)
        let last = store.addNote("Synthetic last note")
        let middle = store.addNote("Synthetic middle note")
        let first = store.addNote("Synthetic first note")
        for id in [last, middle, first] where store.isNoteExpanded(id) { store.toggleNoteExpanded(id) }
        XCTAssertNil(app.currentNote(in: app.board), "A folded note is not the current one")

        app.stepNote(by: -1)
        XCTAssertEqual(store.focusNoteID, last, "Previous note goes around to the last one")
        app.stepNote(by: 1)
        XCTAssertEqual(store.focusNoteID, first)
        let current = try XCTUnwrap(app.currentNote(in: app.board))
        XCTAssertEqual(current.note.id, first)
        let titles = current.menuBar.flatMap { $0 }.map(\.title)
        for title in ["Collapse note", "Detach note", "Color", "Add link…", "Move Down", "Delete note…"] {
            XCTAssertTrue(titles.contains(title), title)
        }

        let other = try XCTUnwrap(store.addSecureNote(title: "Synthetic other note", secret: "synthetic", expiry: .never))
        let secure = try XCTUnwrap(store.addSecureNote(title: "Synthetic secure note", secret: "synthetic", expiry: .never))
        app.stepNote(by: 1)
        XCTAssertEqual(app.currentNote(in: app.board)?.note.id, other, "Next note goes on past a secure note")
        store.rememberOpened(secure)
        XCTAssertEqual(app.currentNote(in: app.board)?.note.id, secure, "The note shown last is the current one")
        store.deleteNote(other)
        app.stepNote(by: 1)
        XCTAssertEqual(app.currentNote(in: app.board)?.note.id, first)

        store.deleteNote(first)
        app.stepNote(by: 1)
        XCTAssertEqual(app.currentNote(in: app.board)?.note.id, middle, "Next note goes on from a deleted note")

        store.detachNote(middle)
        let detached = try XCTUnwrap(app.currentNote(in: try XCTUnwrap(app.noteWindows[middle])))
        XCTAssertEqual(detached.note.id, middle)
        XCTAssertEqual(detached.menuBar.first?.first?.title, "Always on top")
        XCTAssertEqual(detached.menuBar.first?.first?.state, .on)
    }

    func testQuittingWithoutSavingTakesThatButton() {
        let app = AppDelegate()
        var asked = ""
        XCTAssertFalse(
            app.quitsWithoutSaving(["Work", "Home"]) { message, _, buttons in
                asked = message
                return buttons.firstIndex(of: "Keep open") ?? 1
            })
        XCTAssertEqual(asked, "Some changes in Work and Home could not be saved")
        XCTAssertTrue(app.quitsWithoutSaving([]) { _, _, buttons in buttons.firstIndex(of: "Quit without saving") ?? 0 })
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
