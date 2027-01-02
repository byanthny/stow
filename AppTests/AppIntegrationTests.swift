import AppKit
import Foundation
import StowCore
import StowExtensionSDK
import StowSampleExtension
import SwiftUI
import XCTest

@testable import Stow

/// Hosted integration checks of real AppKit objects with synthetic, temporary state.
/// These do not drive the user's desktop, general clipboard, or real GitHub account.
@MainActor
final class AppIntegrationTests: XCTestCase {
    func testASecureNotesSecretReachesNoFileOrBackup() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let secrets = InMemorySecretStore()
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [], secrets: secrets)
        await store.start()
        defer { store.stop() }
        let secret = "synthetic-secret-\(UUID().uuidString)"
        let id = try XCTUnwrap(store.addSecureNote(title: "Synthetic router", secret: secret, expiry: .never))
        store.edit(try XCTUnwrap(store.note(id)), markdown: "Typed into a secure note")
        let saved = await store.flush()
        XCTAssertTrue(saved)

        let files = try XCTUnwrap(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil))
            .allObjects.compactMap { $0 as? URL }
        var scanned = 0
        for file in files where !file.hasDirectoryPath {
            scanned += 1
            XCTAssertNil(try Data(contentsOf: file).range(of: Data(secret.utf8)), file.lastPathComponent)
        }
        XCTAssertGreaterThan(scanned, 1, "The state file and the note's file were checked")
        XCTAssertNil(try StowBackup.encode(store.snapshot()).range(of: Data(secret.utf8)))
        let note = try XCTUnwrap(store.snapshot().notes.first { $0.id == id })
        XCTAssertEqual(note.markdown, "", "Typing never reaches a secure note")
        XCTAssertEqual(note.secure?.title, "Synthetic router")
        XCTAssertEqual(note.boardTitle, "Synthetic router")
        XCTAssertEqual(store.secret(of: id), .found(secret))

        store.deleteNote(id)
        XCTAssertTrue(secrets.ids.isEmpty, "Deleting the note deletes its secret")
    }

    func testASecureNoteStillReadsItsSecretAfterTheProfileReopens() async throws {
        final class Keychains: @unchecked Sendable {
            var stores: [String: InMemorySecretStore] = [:]
            func store(_ scope: String) -> InMemorySecretStore {
                if let store = stores[scope] { return store }
                let store = InMemorySecretStore()
                stores[scope] = store
                return store
            }
        }
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        let keychains = Keychains()
        let first = AppStore(stateURL: url, accessoryProviders: [], makeSecrets: keychains.store)
        await first.start()
        let id = try XCTUnwrap(first.addSecureNote(title: "Synthetic", secret: "kept", expiry: .never))
        let saved = await first.flush()
        XCTAssertTrue(saved)
        first.stop()
        XCTAssertEqual(keychains.stores.count, 1)

        let reopened = AppStore(stateURL: url, accessoryProviders: [], makeSecrets: keychains.store)
        await reopened.start()
        defer { reopened.stop() }
        XCTAssertEqual(reopened.secret(of: id), .found("kept"), "The saved scope finds the same secrets")
        XCTAssertEqual(keychains.stores.count, 1)
    }

    func testMakingANoteSecureMovesItsTextToTheKeychainAndBack() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let secrets = InMemorySecretStore()
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [], secrets: secrets)
        await store.start()
        defer { store.stop() }
        let text = "synthetic-text-\(UUID().uuidString)"
        let id = store.addNote(text)
        var saved = await store.flush()
        XCTAssertTrue(saved)
        let file = store.notesDirectory.appendingPathComponent("\(id.uuidString).md")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), text)

        let address = "https://example.com/synthetic?token=\(UUID().uuidString)"
        store.setLink(id, to: NoteLink(address: address))
        XCTAssertTrue(store.makeSecure(id, title: "Synthetic title", expiry: .never))
        XCTAssertEqual(store.note(id)?.markdown, "")
        XCTAssertNil(store.note(id)?.link)
        let hidden = "\(text)\n\n\(address)"
        XCTAssertEqual(store.secret(of: id), .found(hidden), "The link is hidden with the text")
        saved = await store.flush()
        XCTAssertTrue(saved)
        XCTAssertEqual(try Data(contentsOf: file), Data(), "The note's file is emptied")
        let index = try Data(contentsOf: directory.appendingPathComponent("state.json"))
        for data in [index, try StowBackup.encode(store.snapshot())] {
            XCTAssertNil(data.range(of: Data(text.utf8)))
            XCTAssertNil(data.range(of: Data("token=".utf8)))
        }

        let plain = await store.makePlain(id)
        XCTAssertTrue(plain)
        XCTAssertNil(store.note(id)?.secure)
        XCTAssertEqual(store.note(id)?.markdown, hidden)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), hidden, "Saved before the secret goes")
        XCTAssertTrue(secrets.ids.isEmpty)
    }

    func testAQuitLeavesASecureNoteSecure() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let secrets = InMemorySecretStore()
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [], secrets: secrets)
        await store.start()
        defer { store.stop() }
        let id = try XCTUnwrap(store.addSecureNote(title: "Synthetic", secret: "kept", expiry: .never))
        let saved = await store.terminationSave().value
        XCTAssertTrue(saved)
        let plain = await store.makePlain(id)
        XCTAssertFalse(plain, "Nothing is saved after the final save")
        XCTAssertNotNil(store.note(id)?.secure)
        XCTAssertEqual(store.secret(of: id), .found("kept"))
    }

    func testANoteMadePlainKeepsItsSecretUntilASaveWorks() async throws {
        let directory = try makeDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let secrets = InMemorySecretStore()
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [], secrets: secrets)
        await store.start()
        defer { store.stop() }
        let id = try XCTUnwrap(store.addSecureNote(title: "Synthetic", secret: "kept", expiry: .never))
        var saved = await store.flush()
        XCTAssertTrue(saved)

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        _ = await store.makePlain(id)
        XCTAssertNotNil(store.saveError)
        XCTAssertEqual(secrets.ids, [id], "The text isn't saved yet")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        saved = await store.flush()
        XCTAssertTrue(saved)
        XCTAssertTrue(secrets.ids.isEmpty)

        // Made secure again while it's being saved as plain, it keeps its new secret.
        XCTAssertTrue(store.makeSecure(id, title: "Synthetic", expiry: .never))
        let plain = Task { await store.makePlain(id) }
        while store.note(id)?.secure != nil { await Task.yield() }
        XCTAssertTrue(store.makeSecure(id, title: "Synthetic", expiry: .never))
        _ = await plain.value
        XCTAssertEqual(store.secret(of: id), .found("kept"))
    }

    func testTheLastSaveTakesTheTextOfANoteMadePlainOutOfTheKeychain() async throws {
        for quits in [true, false] {
            let directory = try makeDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let secrets = InMemorySecretStore()
            let store = AppStore(
                stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [], secrets: secrets)
            await store.start()
            let id = try XCTUnwrap(store.addSecureNote(title: "Synthetic", secret: "kept", expiry: .never))
            var saved = await store.flush()
            XCTAssertTrue(saved)
            let plain = Task { await store.makePlain(id) }
            while store.note(id)?.secure != nil { await Task.yield() }
            if quits {
                saved = await store.terminationSave().value
                store.stop()
            } else {
                store.stop()
                saved = await store.saveAndClose()
            }
            XCTAssertTrue(saved)
            _ = await plain.value
            XCTAssertTrue(secrets.ids.isEmpty)
            let loaded = try await StateRepository(url: directory.appendingPathComponent("state.json")).load()
            XCTAssertEqual(loaded.notes.map(\.markdown), ["kept"])
        }
    }

    func testRecoveryWithoutTheNotesFolderKeepsSecureNotesTextAndNotesWrittenSince() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        let secrets = InMemorySecretStore()
        let first = AppStore(stateURL: url, accessoryProviders: [], secrets: secrets)
        await first.start()
        first.secureNotesEnabled = true
        let secure = try XCTUnwrap(first.addSecureNote(title: "Synthetic", secret: "kept", expiry: .never))
        _ = first.addNote("Synthetic note")
        first.stop()
        let saved = await first.saveAndClose()
        XCTAssertTrue(saved)
        let notes = directory.appendingPathComponent("notes")
        try FileManager.default.moveItem(at: notes, to: directory.appendingPathComponent("elsewhere"))

        let store = AppStore(stateURL: url, accessoryProviders: [], secrets: secrets)
        await store.start()
        defer { store.stop() }
        XCTAssertTrue(store.storageNeedsRecovery)
        XCTAssertNil(store.addSecureNote(title: "Too early", secret: "x", expiry: .never))
        let written = store.addNote("Written since")
        await store.recoverState()
        XCTAssertFalse(store.storageNeedsRecovery)
        XCTAssertNil(store.saveError)
        XCTAssertEqual(Set(store.notes.map(\.id)), [secure, written])
        XCTAssertTrue(store.secureNotesEnabled, "Settings stay")
        XCTAssertEqual(store.secret(of: secure), .found("kept"))
        let loaded = try await StateRepository(url: url).load()
        XCTAssertEqual(Set(loaded.notes.map(\.id)), [secure, written])
    }

    func testAFailedKeychainWriteLeavesTheNoteAsItWas() async throws {
        struct Refusing: SecretStore {
            struct Refused: Error {}
            func secret(for id: UUID) throws -> String? { nil }
            func setSecret(_ secret: String, for id: UUID) throws { throw Refused() }
            func removeSecret(for id: UUID) throws {}
        }
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [], secrets: Refusing())
        let id = store.addNote("Synthetic text")
        XCTAssertFalse(store.makeSecure(id, title: "Synthetic", expiry: .never))
        XCTAssertEqual(store.note(id)?.markdown, "Synthetic text")
        XCTAssertNil(store.note(id)?.secure)
        XCTAssertNotNil(store.noteFileMessage)
        XCTAssertFalse(store.makeSecure(store.addNote(""), title: "Empty", expiry: .never), "An empty note has no secret")
        let plain = await store.makePlain(id)
        XCTAssertFalse(plain, "Only a secure note can be made plain")
    }

    func testASecureNoteIsNamedAsSecureWhereverItShows() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [],
            secrets: InMemorySecretStore())
        let named = try XCTUnwrap(store.note(try XCTUnwrap(store.addSecureNote(title: "Router", secret: "x", expiry: .never))))
        let untitled = try XCTUnwrap(store.note(try XCTUnwrap(store.addSecureNote(title: "", secret: "y", expiry: .never))))
        XCTAssertEqual(named.rowLabel, "Router, secure note")
        XCTAssertEqual(untitled.boardTitle, "Secure note", "A secure note without a title still has a name")
        XCTAssertEqual(try XCTUnwrap(store.note(store.addNote("# Plain"))).rowLabel, "Plain")
    }

    func testHiddenPreviewsKeepTitlesOutOfWindowsAndTheMenuBar() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [])
        let note = try XCTUnwrap(store.note(store.addNote("# Synthetic title")))
        XCTAssertEqual(store.shownTitle(note), "Synthetic title")
        store.setHidesNotePreviews(true)
        XCTAssertEqual(store.shownTitle(note), "Note")
        XCTAssertEqual(store.windowTitle(of: note, profileName: "Work"), "Note — Work")
        XCTAssertTrue(store.snapshot().hidesNotePreviews)
        store.setSecureNotesEnabled(true)
        XCTAssertTrue(store.snapshot().secureNotesEnabled)
    }

    func testExpiredSecureNotesGoWithTheirSecrets() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let secrets = InMemorySecretStore()
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [], secrets: secrets)
        let soon = try XCTUnwrap(store.addSecureNote(title: "Soon", secret: "first", expiry: .hour))
        let kept = try XCTUnwrap(store.addSecureNote(title: "Kept", secret: "second", expiry: .never))
        store.removeExpiredSecureNotes(now: .now.addingTimeInterval(30 * 60))
        XCTAssertNotNil(store.note(soon), "Not yet expired")
        store.removeExpiredSecureNotes(now: .now.addingTimeInterval(3_601))
        XCTAssertNil(store.note(soon))
        XCTAssertNotNil(store.note(kept))
        XCTAssertEqual(secrets.ids, [kept])
    }

    func testAnExpiredSecretCantBeReadAndASecretThatWontGoKeepsItsNote() throws {
        struct Stuck: SecretStore {
            struct Refused: Error {}
            let inner = InMemorySecretStore()
            func secret(for id: UUID) throws -> String? { try inner.secret(for: id) }
            func setSecret(_ secret: String, for id: UUID) throws { try inner.setSecret(secret, for: id) }
            func removeSecret(for id: UUID) throws { throw Refused() }
        }
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let secrets = InMemorySecretStore()
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [], secrets: secrets)
        let expired = try XCTUnwrap(store.addSecureNote(title: "Synthetic", secret: "old", expiry: .hour))
        try XCTUnwrap(store.note(expired)).secure?.expiresAt = .now.addingTimeInterval(-1)
        XCTAssertEqual(store.secret(of: expired), .missing, "Past its expiry, a secret isn't read")
        XCTAssertNil(store.note(expired), "Reading it deletes the note")
        XCTAssertTrue(secrets.ids.isEmpty)

        let stuck = AppStore(
            stateURL: directory.appendingPathComponent("stuck.json"), accessoryProviders: [], secrets: Stuck())
        let id = try XCTUnwrap(stuck.addSecureNote(title: "Synthetic", secret: "kept", expiry: .never))
        stuck.deleteNote(id)
        XCTAssertNotNil(stuck.note(id), "A note whose secret can't be removed stays")
        XCTAssertEqual(stuck.secret(of: id), .found("kept"))
        XCTAssertNotNil(stuck.noteFileMessage)
    }

    func testDeletingASecureNotesFileKeepsTheNoteAndItsText() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let secrets = InMemorySecretStore()
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [], secrets: secrets)
        await store.start()
        defer { store.stop() }
        let id = try XCTUnwrap(store.addSecureNote(title: "Synthetic", secret: "kept", expiry: .never))
        let saved = await store.flush()
        XCTAssertTrue(saved)
        let file = await store.repository.noteFileURL(id: id)
        try FileManager.default.removeItem(at: file)

        let savedAgain = await store.flush()
        XCTAssertTrue(savedAgain)
        XCTAssertEqual(store.note(id)?.secure?.title, "Synthetic")
        XCTAssertEqual(store.secret(of: id), .found("kept"))
        XCTAssertEqual(try Data(contentsOf: file), Data(), "The file is back, still empty")
    }

    func testTextFoundInASecureNoteBecomesANoteOfItsOwn() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [],
            secrets: InMemorySecretStore())
        var state = AppState()
        let secure = Note(markdown: "Typed by another app", secure: SecureNote(title: "Synthetic"))
        state.notes = [secure]
        store.adopt(state)
        XCTAssertEqual(store.notes.count, 2)
        XCTAssertEqual(store.note(secure.id)?.markdown, "")
        XCTAssertEqual(store.notes.first { $0.id != secure.id }?.markdown, "Typed by another app")
        XCTAssertNil(store.notes.first { $0.id != secure.id }?.secure)
    }

    func testPastingNeverTurnsACopiedSecretIntoANote() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("StowTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("Plain text", forType: .string)
        XCTAssertEqual(SecretClipboard.pastableText(from: pasteboard), "Plain text")
        SecretClipboard.copy("synthetic secret", to: pasteboard, clearingAfter: .seconds(60))
        XCTAssertNil(SecretClipboard.pastableText(from: pasteboard))
        SecretClipboard.clear(pasteboard: pasteboard)
        XCTAssertNil(pasteboard.string(forType: .string), "Clearing removes the secret")
    }

    func testASecretThatCantBeSavedMakesNoNote() throws {
        struct Refusing: SecretStore {
            struct Refused: Error {}
            func secret(for id: UUID) throws -> String? { nil }
            func setSecret(_ secret: String, for id: UUID) throws { throw Refused() }
            func removeSecret(for id: UUID) throws {}
        }
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(
            stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [], secrets: Refusing())
        let count = store.notes.count
        XCTAssertNil(store.addSecureNote(title: "Synthetic", secret: "refused", expiry: .never))
        XCTAssertEqual(store.notes.count, count)
        XCTAssertNotNil(store.noteFileMessage)
    }

    func testCopyingASecretMarksItConcealedAndClearsItUnlessReplaced() async {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("StowTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let clearing = SecretClipboard.copy("synthetic secret", to: pasteboard, clearingAfter: .milliseconds(50))
        XCTAssertEqual(pasteboard.string(forType: .string), "synthetic secret")
        XCTAssertNotNil(pasteboard.data(forType: SecretClipboard.concealedType))
        await clearing.value
        XCTAssertNil(pasteboard.string(forType: .string), "The secret is cleared")

        let replaced = SecretClipboard.copy("synthetic secret", to: pasteboard, clearingAfter: .milliseconds(50))
        pasteboard.clearContents()
        pasteboard.setString("Copied since", forType: .string)
        await replaced.value
        XCTAssertEqual(pasteboard.string(forType: .string), "Copied since", "Something copied since stays")
    }

    func testASecondCopiedSecretKeepsItsOwnTimeOnTheClipboard() async {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("StowTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let first = SecretClipboard.copy("first secret", to: pasteboard, clearingAfter: .milliseconds(50))
        let second = SecretClipboard.copy("second secret", to: pasteboard, clearingAfter: .milliseconds(500))
        await first.value
        XCTAssertEqual(pasteboard.string(forType: .string), "second secret", "The first copy's time doesn't end it")
        await second.value
        XCTAssertNil(pasteboard.string(forType: .string), "It goes when its own time is up")
    }

    func testSampleCardsShowOnlyWhileTheyAreOn() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [])
        await store.refreshModules()
        XCTAssertTrue(store.moduleSections.isEmpty, "Sample cards are off by default")
        store.setModule(SyntheticModule.id, on: true)
        await store.refreshModules()
        XCTAssertEqual(store.moduleSections.map(\.title), ["Sample cards"])
        XCTAssertEqual(store.moduleSections.first?.cards.count, 3)
        store.setModuleSetting("itemCount", of: SyntheticModule.id, to: .number(5))
        await store.refreshModules()
        XCTAssertEqual(store.moduleSections.first?.cards.count, 5)
        XCTAssertEqual(store.snapshot().moduleInstances.first?.configuration, .object(["itemCount": .number(5)]))
        store.setModule(SyntheticModule.id, on: false)
        XCTAssertTrue(store.moduleSections.isEmpty)
        await store.refreshModules()
        XCTAssertTrue(store.boardCards.isEmpty, "A module that's off shows no cards")
    }

    func testModulesKeepTheirScheduleAndTheirSettingsWhileOff() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [])
        let start = ContinuousClock.now
        var elapsed = Duration.zero
        store.now = { start + elapsed }
        let id = "org.stow.sample-cards"
        let run = store.run(of: id)
        XCTAssertTrue(store.optionalModules.contains { $0.id == id })
        XCTAssertEqual(store.moduleSetting("itemCount", of: id), .number(3), "A setting starts at its default")
        store.setModuleSetting("itemCount", of: id, to: .number(50))
        store.setModuleSetting("itemCount", of: id, to: .string("many"))
        store.setModuleSetting("unknown", of: id, to: .number(1))
        XCTAssertEqual(store.snapshot().moduleInstances.first?.configuration, .object(["itemCount": .number(20)]))
        XCTAssertFalse(store.isModuleOn(id), "Changing a setting turns nothing on")
        await store.refreshModules()
        XCTAssertNil(run.lastAttempt, "A module that's off isn't refreshed")

        store.setModule(id, on: true)
        for task in store.ownedTasks.values { await task.value }
        XCTAssertEqual(run.lastAttempt, start, "Turning a module on refreshes it")
        XCTAssertFalse(run.isStale)
        XCTAssertEqual(store.moduleSections.first?.cards.count, 20)
        elapsed = .seconds(3_599)
        await store.refreshModules(.timer)
        await store.refreshModules(.activation)
        XCTAssertEqual(run.lastAttempt, start, "It asked for an hour between refreshes, and none on activation")
        elapsed = .seconds(3_600)
        await store.refreshModules(.timer)
        XCTAssertEqual(run.lastAttempt, start + elapsed)
        elapsed = .seconds(3_601)
        await store.refreshBoard()
        XCTAssertEqual(run.lastAttempt, start + elapsed, "Refresh board always asks")

        store.setModule(id, on: false)
        XCTAssertTrue(store.moduleSections.isEmpty)
        XCTAssertEqual(store.moduleSetting("itemCount", of: id), .number(20), "Turning a module off keeps its settings")
    }

    func testAModuleMovesToItsOwnWindowAndClosingItPutsItBack() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = try await prepare(directory)
        defer { dispose(app) }
        let store: AppStore = app.store
        let (id, section) = ("org.stow.sample-cards", "org.stow.sample-cards.items")
        store.openModuleWindow(id)
        XCTAssertTrue(app.moduleWindows.isEmpty, "A module that's off has no window")
        store.setModule(id, on: true)
        for task in store.ownedTasks.values { await task.value }
        XCTAssertTrue(app.moduleWindows.isEmpty, "Modules start on the board")
        XCTAssertEqual(store.boardRows().map(\.id).last, section)

        store.openModuleWindow(id)
        let panel = try XCTUnwrap(app.moduleWindows[id])
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.title, "Sample cards")
        XCTAssertEqual(panel.level, .floating)
        XCTAssertEqual(store.boardRows().map(\.id).last, "window.\(id)", "One line stays on the board")
        XCTAssertFalse(store.boardRows().contains { $0.id == section })
        XCTAssertEqual(store.boardRows(inWindowOf: id).map(\.id), [section])
        XCTAssertFalse(store.windowSummary(of: id).text.isEmpty)
        store.toggleModuleAlwaysOnTop(id)
        XCTAssertEqual(panel.level, .normal)

        store.setModule(id, on: false)
        XCTAssertFalse(panel.isVisible, "Turning the module off closes its window")
        XCTAssertNil(app.moduleWindows[id])
        XCTAssertFalse(store.boardRows().contains { $0.id.contains(id) })
        store.setModule(id, on: true)
        let reopened = try XCTUnwrap(app.moduleWindows[id], "It comes back in its window")
        XCTAssertEqual(reopened.level, .normal)

        reopened.performClose(nil)
        XCTAssertNil(app.moduleWindows[id])
        XCTAssertTrue(store.isModuleOn(id), "Closing the window leaves the module on")
        XCTAssertEqual(store.boardRows().map(\.id).last, section)
    }

    func testAModulesWindowSurvivesARestartAndAClose() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = "org.stow.sample-cards"
        let first = try await prepare(directory)
        defer { dispose(first) }
        first.store.setModule(id, on: true)
        first.store.openModuleWindow(id)
        let panel = try XCTUnwrap(first.moduleWindows[id])
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let frame = NSRect(
            x: screen.minX + 30, y: screen.minY + 40, width: min(330, screen.width), height: min(290, screen.height))
        panel.setFrame(frame, display: true)
        first.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: panel))
        let saved = await first.store.flush()
        XCTAssertTrue(saved)
        dispose(first)

        let second = try await prepare(directory)
        defer { dispose(second) }
        let restored = try XCTUnwrap(second.moduleWindows[id])
        XCTAssertTrue(restored.isVisible)
        assertFrame(restored.frame, equals: frame)
        XCTAssertEqual(second.store.snapshot().moduleWindows[id]?.isOpen, true)
        restored.performClose(nil)
        second.store.openModuleWindow(id)
        assertFrame(try XCTUnwrap(second.moduleWindows[id]).frame, equals: frame)
    }

    func testPanelsAndIconsAreSwitchesAndEveryModuleHasAnIcon() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [])
        XCTAssertFalse(store.base.boardLayout.showsModulePanels || store.base.boardLayout.showsModuleIcons)
        store.setShowsModulePanels(true)
        store.setShowsModuleIcons(true)
        XCTAssertTrue(store.snapshot().boardLayout.showsModulePanels && store.snapshot().boardLayout.showsModuleIcons)
        store.resetBoardLayout()
        XCTAssertEqual(store.base.boardLayout, BoardLayout(), "Reset turns both off")
        XCTAssertEqual(store.symbol(of: "org.stow.github"), "arrow.triangle.pull")
        XCTAssertEqual(store.symbol(of: "org.stow.sample-cards"), "square.on.square")
        XCTAssertEqual(store.symbol(of: "org.example.unknown"), "puzzlepiece.extension")
    }

    func testAModuleTakesTheColorsPickedForIt() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(stateURL: directory.appendingPathComponent("state.json"), accessoryProviders: [])
        let (picked, other) = ("org.stow.sample-cards", "org.stow.github")
        let before = (picked: store.theme.snapshot.panel(of: picked), other: store.theme.snapshot.panel(of: other))
        XCTAssertNotEqual(before.picked, before.other)
        store.setModuleColor(\.panel, of: picked, to: "#10301F")
        XCTAssertEqual(store.snapshot().appearance.moduleColors, [picked: ModuleColors(panel: "#10301F")])
        let panel = store.theme.snapshot.panel(of: picked)
        XCTAssertEqual(panel.fill, "#10301F")
        XCTAssertNotEqual(panel.card, before.picked.card, "Its cards follow it")
        XCTAssertEqual(store.theme.snapshot.panel(of: other), before.other)
        let colors = store.theme.snapshot.on(panel).settings.colors
        XCTAssertEqual([colors.surface, colors.note], [panel.card, panel.note])
        store.resetModuleColors(of: picked)
        XCTAssertEqual(store.base.appearance.moduleColors, [:])
        XCTAssertEqual(store.theme.snapshot.panel(of: picked), before.picked)
    }

    func testDetachedCloseHideReopenAndExplicitDelete() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = try await prepare(directory)
        defer { dispose(app) }
        let id = app.store.addNote("Synthetic lifecycle note")
        app.store.detachNote(id)
        let panel = try XCTUnwrap(app.noteWindows[id])
        XCTAssertTrue(panel.isVisible)

        panel.performClose(nil)
        XCTAssertEqual(app.store.note(id)?.markdown, "Synthetic lifecycle note")
        XCTAssertEqual(app.store.note(id)?.isDetached, false)
        XCTAssertNil(app.noteWindows[id])

        app.store.detachNote(id)
        let reopened = try XCTUnwrap(app.noteWindows[id])
        app.board.orderOut(nil)
        XCTAssertFalse(app.board.isVisible)
        XCTAssertTrue(reopened.isVisible)
        XCTAssertFalse(app.applicationShouldTerminateAfterLastWindowClosed(NSApp))
        XCTAssertTrue(app.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true))
        XCTAssertTrue(app.board.isVisible)
        XCTAssertTrue(reopened.isVisible)

        app.store.toggleSample(noteID: id)
        app.store.deleteNote(id)
        XCTAssertNil(app.store.note(id))
        XCTAssertNil(app.noteWindows[id])
        XCTAssertFalse(reopened.isVisible)
        XCTAssertFalse(app.store.base.extensionInstances.contains { $0.noteID == id })
        let saved = await app.store.flush()
        XCTAssertTrue(saved)
        let persisted = try await StateRepository(url: stateURL(directory)).load()
        XCTAssertFalse(persisted.notes.contains { $0.id == id })
    }

    func testFlushedLastEditAndDetachedGeometrySurviveTwoReconstructions() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try await prepare(directory)
        defer { dispose(first) }
        let id = first.store.addNote("Before final edit")
        first.store.detachNote(id)
        XCTAssertEqual(first.noteWindows[id]?.level, .floating)
        first.store.toggleAlwaysOnTop(id)
        let originalPanel = try XCTUnwrap(first.noteWindows[id])
        XCTAssertEqual(originalPanel.level, .normal)

        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let noteFrame = NSRect(
            x: screen.minX + 30, y: screen.minY + 40,
            width: min(360, screen.width), height: min(400, screen.height))
        let boardFrame = NSRect(
            x: screen.minX + 50, y: screen.minY + 60,
            width: min(390, screen.width), height: min(580, screen.height))
        originalPanel.setFrame(noteFrame, display: true)
        first.board.setFrame(boardFrame, display: true)
        first.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: originalPanel))
        first.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: first.board))
        first.store.editNote(
            id, markdown: "Final edit immediately before flush\nhttps://github.com/example/synthetic/pull/42")
        let saved = await first.store.flush()
        XCTAssertTrue(saved)
        dispose(first)

        let second = try await prepare(directory)
        defer { dispose(second) }
        XCTAssertEqual(
            second.store.note(id)?.markdown,
            "Final edit immediately before flush\nhttps://github.com/example/synthetic/pull/42")
        XCTAssertEqual(second.store.note(id)?.isDetached, true)
        XCTAssertEqual(second.store.note(id)?.isAlwaysOnTop, false)
        let secondPanel = try XCTUnwrap(second.noteWindows[id])
        XCTAssertEqual(secondPanel.level, .normal)
        assertFrame(secondPanel.frame, equals: noteFrame)
        assertFrame(second.board.frame, equals: boardFrame)
        second.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: secondPanel))
        second.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: second.board))
        let savedAgain = await second.store.flush()
        XCTAssertTrue(savedAgain)
        dispose(second)

        let third = try await prepare(directory)
        defer { dispose(third) }
        assertFrame(try XCTUnwrap(third.noteWindows[id]).frame, equals: noteFrame)
        assertFrame(third.board.frame, equals: boardFrame)
    }

    func testSampleEnableDisableAndConfigurationPersist() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = try await prepare(directory)
        defer { dispose(app) }
        let id = app.store.addNote("Synthetic accessory owner")
        app.store.toggleSample()
        app.store.toggleSample(noteID: id)
        await app.store.refreshAccessories()
        XCTAssertTrue(app.store.sampleEnabled())
        XCTAssertTrue(app.store.sampleEnabled(noteID: id))
        let instanceIndex = try XCTUnwrap(app.store.base.extensionInstances.firstIndex { $0.noteID == id })
        let instanceID = app.store.base.extensionInstances[instanceIndex].id
        app.store.base.extensionInstances[instanceIndex].configurationVersion = 7
        app.store.base.extensionInstances[instanceIndex].configuration = .object(["synthetic-setting": .string("kept")]
        )
        app.store.toggleSample(noteID: id)
        XCTAssertFalse(app.store.sampleEnabled(noteID: id))
        XCTAssertNil(app.store.accessoryResults[instanceID])
        let saved = await app.store.flush()
        XCTAssertTrue(saved)
        dispose(app)

        let restored = try await prepare(directory)
        defer { dispose(restored) }
        XCTAssertTrue(restored.store.sampleEnabled())
        XCTAssertFalse(restored.store.sampleEnabled(noteID: id))
        let instance = try XCTUnwrap(restored.store.base.extensionInstances.first { $0.id == instanceID })
        XCTAssertEqual(instance.configurationVersion, 7)
        XCTAssertEqual(instance.configuration, .object(["synthetic-setting": .string("kept")]))
    }

    func testCorruptAndNewerStateRemainUntouchedUntilExplicitRecovery() async throws {
        for original in [Data("not json: synthetic corrupt state".utf8), Data("{\"schemaVersion\":9999}".utf8)] {
            let directory = try makeDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = stateURL(directory)
            try original.write(to: url)
            let app = AppDelegate()
            await app.prepare(stateURL: url, isDemo: true)
            defer { dispose(app) }
            XCTAssertTrue(app.store.storageNeedsRecovery)
            XCTAssertNotNil(app.store.saveError)
            let id = app.store.addNote("New in-memory synthetic note")
            let blocked = await app.store.flush()
            XCTAssertFalse(blocked)
            XCTAssertEqual(try Data(contentsOf: url), original)

            await app.store.recoverState()
            XCTAssertFalse(app.store.storageNeedsRecovery)
            let backups = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("state.json.backup-") }
            XCTAssertEqual(backups.count, 1)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), original)
            let recovered = try await StateRepository(url: url).load()
            XCTAssertEqual(recovered.notes.first { $0.id == id }?.markdown, "New in-memory synthetic note")
        }
    }

    func testNativeEditorRepeatedFocusAndPrivatePasteboardInsertion() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = try await prepare(directory)
        defer { dispose(app) }
        let id = app.store.addNote()
        app.store.detachNote(id)
        let panel = try XCTUnwrap(app.noteWindows[id])
        let foundEditor = await waitUntil {
            panel.contentView?.layoutSubtreeIfNeeded()
            return self.textViews(in: panel.contentView).count == 1
        }
        XCTAssertTrue(foundEditor)
        let editor = try XCTUnwrap(textViews(in: panel.contentView).first)
        app.store.requestFocus(id)
        let initiallyFocused = await waitUntil { panel.firstResponder === editor }
        XCTAssertTrue(initiallyFocused)
        XCTAssertTrue(panel.makeFirstResponder(nil))
        XCTAssertFalse(panel.firstResponder === editor)
        app.store.requestFocus(id)
        let focusedAgain = await waitUntil { panel.firstResponder === editor }
        XCTAssertTrue(focusedAgain, "A fresh request for the same note must return keyboard focus")

        let pasteboard = NSPasteboard(name: .init("org.stow.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let ordinaryText = "https://github.com/example/synthetic/pull/42\nPersonal Markdown **stays text**"
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString(ordinaryText, forType: .string))
        let previousPins = app.store.base.pins
        let previousNoteCount = app.store.snapshot().notes.count
        XCTAssertTrue(editor.readSelection(from: pasteboard, type: .string))
        // readSelection is an AppKit editor API, not a simulated Command-V event.
        editor.didChangeText()
        XCTAssertEqual(editor.string, ordinaryText)
        XCTAssertEqual(app.store.note(id)?.markdown, ordinaryText)
        XCTAssertEqual(app.store.base.pins, previousPins)
        XCTAssertEqual(app.store.snapshot().notes.count, previousNoteCount)
        let saved = await app.store.flush()
        XCTAssertTrue(saved)
        let persisted = try await StateRepository(url: stateURL(directory)).load()
        XCTAssertEqual(persisted.notes.first { $0.id == id }?.markdown, ordinaryText)
    }

    func testRestoredFrameRejectsNonFiniteAndClampsOffscreenGeometry() {
        let fallback = NSRect(x: 20, y: 20, width: 350, height: 380)
        let minimum = NSSize(width: 260, height: 180)
        let invalid = WindowFrame(x: .nan, y: .infinity, width: 500, height: 500)
        assertFrame(
            restoredFrame(invalid, fallback: fallback, minimum: minimum),
            equals: restoredFrame(nil, fallback: fallback, minimum: minimum))
        let frame = restoredFrame(
            .init(x: 1e8, y: -1e8, width: 1e7, height: 1e7),
            fallback: fallback, minimum: minimum)
        XCTAssertTrue([frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite))
        let screens = NSScreen.screens.map(\.visibleFrame)
        XCTAssertTrue(
            screens.contains { screen in
                frame.minX >= screen.minX - 0.5 && frame.minY >= screen.minY - 0.5
                    && frame.maxX <= screen.maxX + 0.5 && frame.maxY <= screen.maxY + 0.5
            })
    }

    func testNoteEditorDoesNotRequestImagesOrLinks() async throws {
        NoteNetworkTripwire.reset()
        XCTAssertTrue(URLProtocol.registerClass(NoteNetworkTripwire.self))
        defer { URLProtocol.unregisterClass(NoteNetworkTripwire.self) }
        let window = NSWindow(
            contentRect: NSRect(x: 10, y: 10, width: 420, height: 400),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let source = """
            # Synthetic note

            ![block image](https://stow-note.invalid/block.png)

            text ![inline image](http://stow-note.invalid/inline.png) after image

            [Safe test link](https://stow-note.invalid/link)
            """
        let host = NSHostingView(
            rootView: NativeEditor(text: .constant(source), focusRequestID: UUID(), appearance: .paper))
        window.contentView = host
        window.orderFront(nil)
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertGreaterThan(host.bounds.width, 0)
        XCTAssertEqual(
            NoteNetworkTripwire.requestCount, 0,
            "Showing image and link Markdown must not fetch their URLs")
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "StowAppTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func stateURL(_ directory: URL) -> URL { directory.appendingPathComponent("state.json") }

    private func prepare(_ directory: URL) async throws -> AppDelegate {
        let url = stateURL(directory)
        if !FileManager.default.fileExists(atPath: url.path) {
            var initial = AppState()
            initial.githubEnabled = false
            initial.notes = [Note(markdown: "Synthetic seed note")]
            try await StateRepository(url: url).save(initial)
        }
        let app = AppDelegate()
        await app.prepare(stateURL: url, isDemo: true)
        return app
    }

    private func dispose(_ app: AppDelegate) {
        guard let manager = app.manager else { return }
        for session in manager.sessions.values { session.stop() }
    }

    private func assertFrame(
        _ actual: NSRect, equals expected: NSRect,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: 0.5, file: file, line: line)
    }

    private func textViews(in root: NSView?) -> [NSTextView] {
        guard let root else { return [] }
        return (root as? NSTextView).map { [$0] } ?? root.subviews.flatMap { textViews(in: $0) }
    }

    private func waitUntil(_ predicate: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<50 {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return predicate()
    }
}

private final class NoteRequestCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
    func reset() {
        lock.lock()
        count = 0
        lock.unlock()
    }
    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

/// Fails closed for synthetic note URLs if the editor ever tries to load them.
private final class NoteNetworkTripwire: URLProtocol, @unchecked Sendable {
    private static let counter = NoteRequestCounter()
    static var requestCount: Int { counter.value }
    static func reset() { counter.reset() }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "stow-note.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.counter.increment()
        client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
    }
    override func stopLoading() {}
}
