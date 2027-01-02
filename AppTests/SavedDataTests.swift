import Foundation
import StowCore
import XCTest

@testable import Stow

/// What a profile's store does with saved data, without windows, with synthetic, temporary state.
@MainActor
final class SavedDataTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private let secrets = InMemorySecretStore()
    private var stateURL: URL { folder.appendingPathComponent("state.json") }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "StowSavedDataTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: folder) }

    func testARestoreLeavesPrivacySettingsOn() async throws {
        let store = await open()
        defer { store.stop() }
        store.setHidesNotePreviews(true)
        store.setKeepsOnlySelectedOwners(true)
        var backup = AppState()
        backup.notes = [Note(markdown: "Synthetic restored note")]
        let restored = await store.restoreBackup(backup)
        XCTAssertTrue(restored)
        XCTAssertEqual(store.notes.map(\.markdown), ["Synthetic restored note"])
        XCTAssertTrue(store.hidesNotePreviews)
        XCTAssertTrue(store.base.keepsOnlySelectedOwners)
    }

    func testARestoreOverDataThatDidNotOpenKeepsSecureNotesReadable() async throws {
        let first = await open()
        let secure = try XCTUnwrap(first.addSecureNote(title: "Synthetic", secret: "synthetic secret", expiry: .never))
        let damaged = first.addNote("Synthetic note")
        first.setHidesNotePreviews(true)
        _ = await first.flush()
        let backup = try StowBackup.decode(StowBackup.encode(first.snapshot()))
        let scope = first.base.secretScope
        first.stop()
        try Data([0xFF]).write(to: first.notesDirectory.appendingPathComponent("\(damaged.uuidString).md"))

        let store = await open()
        defer { store.stop() }
        XCTAssertTrue(store.storageNeedsRecovery)
        let restored = await store.restoreBackup(backup)
        XCTAssertTrue(restored)
        XCTAssertNotNil(scope)
        XCTAssertEqual(store.base.secretScope, scope)
        XCTAssertEqual(store.secret(of: secure), .found("synthetic secret"))
        XCTAssertTrue(store.hidesNotePreviews)
        XCTAssertEqual(store.note(damaged)?.markdown, "Synthetic note")
        XCTAssertEqual(store.noteFileMessage?.contains("What Stow couldn’t read"), true)
    }

    func testAProfileANewerStowSavedIsLeftAlone() async throws {
        let newer = AppState.currentVersion + 1
        for (outer, inner) in [(2, newer), (3, newer), (3, AppState.currentVersion)] {
            let name = "notes-\(UUID().uuidString)"
            let saved = Data(
                #"{"schemaVersion":\#(outer),"notesDirectoryName":"\#(name)","metadata":{"schemaVersion":\#(inner)}}"#.utf8)
            try saved.write(to: stateURL)
            let store = await open()
            defer { store.stop() }
            XCTAssertTrue(store.storageNeedsRecovery)
            XCTAssertTrue(store.needsNewerStow)
            XCTAssertEqual(store.notesDirectory.lastPathComponent, name, "Open notes folder shows the notes")
            XCTAssertEqual(
                store.saveError,
                "A newer version of Stow saved this profile. Nothing was changed. Update Stow to open it. Notes you write here can’t be saved."
            )
            let quit = await store.terminationSave().value
            XCTAssertTrue(quit, "Without changes there is nothing to ask about")
            store.cancelTermination()
            store.addNote("Synthetic note")
            let flushed = await store.flush()
            XCTAssertFalse(flushed)
            let restored = await store.restoreBackup(AppState())
            XCTAssertFalse(restored)
            let quitAfterTyping = await store.terminationSave().value
            XCTAssertFalse(quitAfterTyping)
            XCTAssertEqual(try Data(contentsOf: stateURL), saved)
        }
    }

    func testARecoveryTakesBackThatItWasNeeded() async throws {
        let first = await open()
        first.addNote("Synthetic note")
        _ = await first.flush()
        first.stop()
        // Nothing unreadable is left to report once the notes folder is gone.
        try FileManager.default.removeItem(at: first.notesDirectory)
        let store = await open()
        defer { store.stop() }
        XCTAssertNil(store.addSecureNote(title: "Synthetic", secret: "synthetic secret", expiry: .never))
        XCTAssertNotNil(store.noteFileMessage)
        await store.recoverState()
        XCTAssertFalse(store.storageNeedsRecovery)
        XCTAssertNil(store.noteFileMessage)
    }

    func testAnOutsideEditUndoneInStowStaysUndone() async throws {
        let store = await open()
        defer { store.stop() }
        // Without the watcher, only this test's saves run.
        store.notesWatcher?.stop()
        if let presenter = store.notesPresenter { NSFileCoordinator.removeFilePresenter(presenter) }
        let id = store.addNote("- [ ] Synthetic")
        _ = await store.flush()
        let file = store.notesDirectory.appendingPathComponent("\(id.uuidString).md")
        try Data("- [x] Synthetic".utf8).write(to: file)
        _ = await store.flush()
        XCTAssertEqual(store.note(id)?.markdown, "- [x] Synthetic")
        store.editNote(id, markdown: "- [ ] Synthetic")
        _ = await store.flush()
        XCTAssertEqual(store.notes.map(\.markdown), ["- [ ] Synthetic"])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "- [ ] Synthetic")
    }

    func testASecretLeftInItsNotesFileAddsNoNote() async throws {
        let first = await open()
        let id = first.addNote("synthetic secret", link: .web(try XCTUnwrap(WebLink("https://example.com/spec"))))
        XCTAssertTrue(first.makeSecure(id, title: "Synthetic", expiry: .never))
        _ = await first.flush()
        first.stop()
        let file = first.notesDirectory.appendingPathComponent("\(id.uuidString).md")
        try Data("synthetic secret".utf8).write(to: file)

        let store = await open()
        defer { store.stop() }
        XCTAssertEqual(store.notes.map(\.id), [id])
        XCTAssertEqual(store.secret(of: id), .found("synthetic secret\n\nhttps://example.com/spec"))
        XCTAssertEqual(try Data(contentsOf: file), Data())

        store.stop()
        try Data("written by another app".utf8).write(to: file)
        let reopened = await open()
        defer { reopened.stop() }
        XCTAssertEqual(reopened.notes.map(\.markdown).sorted(), ["", "written by another app"])
    }

    func testACopyMadeWhileSavingFailsKeepsWhatIsInMemory() async throws {
        let store = await open()
        defer { store.stop() }
        let typed = store.addNote("first")
        let damaged = store.addNote("second")
        _ = await store.flush()
        try Data([0xFF]).write(to: store.notesDirectory.appendingPathComponent("\(damaged.uuidString).md"))
        store.editNote(typed, markdown: "typed since")
        let copy = try await store.portableSnapshot()
        XCTAssertEqual(copy.notes.map(\.markdown).sorted(), ["second", "typed since"])
        XCTAssertNotNil(store.saveError, "An export says so when this is set")
    }

    private func open() async -> AppStore {
        let store = AppStore(stateURL: stateURL, accessoryProviders: [], secrets: secrets, modules: [])
        await store.start()
        return store
    }
}
