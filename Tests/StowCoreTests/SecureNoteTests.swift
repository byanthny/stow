import Foundation
import XCTest

@testable import StowCore

final class SecureNoteTests: XCTestCase {
    private let made = Date(timeIntervalSince1970: 1_800_000_000)

    private func encoded(_ note: Note) throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(note)) as? [String: Any])
    }

    private func decoded(_ object: [String: Any]) throws -> Note {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Note.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func testASecureNoteSavesOnlyItsTitleAndExpiry() throws {
        let note = Note(secure: SecureNote(title: "Synthetic router", expiresAt: made), createdAt: made, updatedAt: made)
        let object = try encoded(note)
        XCTAssertEqual(object["markdown"] as? String, "")
        XCTAssertEqual((object["secure"] as? [String: Any])?["title"] as? String, "Synthetic router")
        XCTAssertEqual(try decoded(object), note)
        XCTAssertNil(try encoded(Note(markdown: "Plain")).keys.first { $0 == "secure" }, "Other notes write no key")
    }

    func testAnUnreadableSecureValueKeepsTheNote() throws {
        var object = try encoded(Note(secure: SecureNote(title: "Synthetic"), createdAt: made, updatedAt: made))
        object["secure"] = "not secure details"
        let note = try decoded(object)
        XCTAssertNil(note.secure)
        XCTAssertEqual(note.markdown, "")
    }

    func testRowsAndWindowsShowOnlyTheTitle() {
        let note = Note(secure: SecureNote(title: "Synthetic Wi-Fi"))
        XCTAssertEqual(note.boardTitle, "Synthetic Wi-Fi")
        XCTAssertEqual(note.windowTitle(profileName: "Work"), "Synthetic Wi-Fi — Work")
        XCTAssertEqual(Note(secure: SecureNote(title: "")).boardTitle, "Secure note")
        XCTAssertEqual(SecureNote(title: String(repeating: "t", count: 500)).title.count, 200)
    }

    func testExpiryTimes() {
        XCTAssertEqual(SecureNoteExpiry.hour.expiry(from: made), made.addingTimeInterval(3_600))
        XCTAssertEqual(SecureNoteExpiry.day.expiry(from: made), made.addingTimeInterval(86_400))
        XCTAssertEqual(SecureNoteExpiry.week.expiry(from: made), made.addingTimeInterval(604_800))
        XCTAssertNil(SecureNoteExpiry.never.expiry(from: made))
        let expiring = SecureNote(title: "Synthetic", expiresAt: made)
        XCTAssertFalse(expiring.isExpired(at: made.addingTimeInterval(-1)))
        XCTAssertTrue(expiring.isExpired(at: made))
        XCTAssertFalse(SecureNote(title: "Synthetic").isExpired(at: .distantFuture))
    }

    func testMarkdownExportLeavesSecureNotesOut() {
        let files = MarkdownTransfer.files(for: [Note(markdown: "# Plain"), Note(secure: SecureNote(title: "Hidden"))])
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files.map(\.source), ["# Plain"])
    }

    func testTextAnotherAppWritesIntoASecureNotesFileIsKeptAsAPlainNote() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StowSecureNoteTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = StateRepository(url: root.appendingPathComponent("state.json"))
        var state = try await repository.load()
        let secure = Note(secure: SecureNote(title: "Synthetic"))
        state.notes = [secure]
        try await repository.save(state)
        let file = await repository.noteFileURL(id: secure.id)
        XCTAssertEqual(try Data(contentsOf: file), Data(), "A secure note's file is empty")
        try Data("Typed by another app".utf8).write(to: file, options: .atomic)

        let result = try await repository.saveMerging(state)
        let kept = try XCTUnwrap(result.state.notes.first { $0.id == secure.id })
        XCTAssertEqual(kept.markdown, "")
        XCTAssertEqual(kept.secure, secure.secure)
        let copy = try XCTUnwrap(result.state.notes.first { $0.id != secure.id })
        XCTAssertEqual(copy.markdown, "Typed by another app")
        XCTAssertNil(copy.secure, "The outside text becomes a plain note")
    }

    func testTheTextStaysInItsFileUntilTheIndexSaysTheNoteIsSecure() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("StowSecureNoteTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        let url = root.appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        var state = try await repository.load()
        var note = Note(markdown: "Synthetic text")
        state.notes = [note]
        try await repository.save(state)
        let file = await repository.noteFileURL(id: note.id)
        note.markdown = ""
        note.secure = SecureNote(title: "Synthetic")
        state.notes = [note]

        // The index can't be written, as when the disk fills up, but the notes folder can.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        do {
            try await repository.save(state)
            XCTFail("The index can't be written")
        } catch { XCTAssertEqual(error as? StateError, .unwritable) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let reopened = try await StateRepository(url: url).load()
        XCTAssertEqual(reopened.notes.map(\.markdown), ["Synthetic text"], "Quitting now loses nothing")

        try await repository.save(state)
        XCTAssertEqual(try Data(contentsOf: file), Data(), "The next good save empties the file")
        let saved = try await StateRepository(url: url).load()
        XCTAssertEqual(saved.notes.first?.secure, note.secure)
    }

    func testASecureNoteWhoseFileIsMissingStays() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StowSecureNoteTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        var state = try await repository.load()
        let secure = Note(secure: SecureNote(title: "Synthetic"))
        state.notes = [secure, Note(markdown: "Plain")]
        try await repository.save(state)
        try FileManager.default.removeItem(at: await repository.noteFileURL(id: secure.id))
        let reloaded = try await StateRepository(url: url).load()
        XCTAssertEqual(reloaded.notes.first { $0.id == secure.id }?.secure, secure.secure)
    }

    func testDeletingASecureNotesFileWhileStowRunsWritesItAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StowSecureNoteTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = StateRepository(url: root.appendingPathComponent("state.json"))
        var state = try await repository.load()
        let secure = Note(secure: SecureNote(title: "Synthetic"))
        let plain = Note(markdown: "Plain")
        state.notes = [secure, plain]
        try await repository.save(state)
        let file = await repository.noteFileURL(id: secure.id)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.removeItem(at: await repository.noteFileURL(id: plain.id))

        let result = try await repository.saveMerging(state)
        XCTAssertEqual(result.externallyDeletedIDs, [plain.id], "Only the plain note goes with its file")
        XCTAssertEqual(result.state.notes, [secure])
        XCTAssertTrue(result.conflictNoteIDs.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data(), "The file is back, still empty")
    }

    func testTheSecretScopeStaysOnThisMacAndOutOfBackups() throws {
        var local = AppState()
        local.secretScope = UUID()
        var incoming = AppState()
        incoming.secretScope = UUID()
        XCTAssertEqual(incoming.keepingMachineLocalSettings(from: local).secretScope, local.secretScope)
        XCTAssertNil(incoming.preparedForArrival().secretScope, "A profile new to this Mac names its own secrets")
        XCTAssertEqual(
            local.preparedForArrival(keepingSecretScope: true).secretScope, local.secretScope,
            "A profile put back finds its secrets again")
        let backup = try StowBackup.decode(StowBackup.encode(local))
        XCTAssertNil(backup.secretScope, "Backups don't carry it")
        let encoder = JSONEncoder()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(local)) as? [String: Any])
        object["secretScope"] = "not an id"
        let decoded = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.secretScope, "An unreadable scope reads as none")
    }

    func testTheSecureNotesAndHiddenPreviewSettingsStartOffAndReadLeniently() throws {
        let state = AppState()
        XCTAssertFalse(state.secureNotesEnabled)
        XCTAssertFalse(state.hidesNotePreviews)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        XCTAssertNil(object["secureNotesEnabled"], "Nothing is written while off")
        XCTAssertNil(object["hidesNotePreviews"])
        var on = state
        on.secureNotesEnabled = true
        on.hidesNotePreviews = true
        XCTAssertEqual(try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(on)), on)
        object["secureNotesEnabled"] = "yes"
        object["hidesNotePreviews"] = 1
        let unreadable = try JSONDecoder().decode(AppState.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(unreadable.secureNotesEnabled)
        XCTAssertFalse(unreadable.hidesNotePreviews)
    }

    func testOnlyAHeadingWithMoreBelowIsOfferedAsATitle() {
        XCTAssertEqual(Note(markdown: "# Router\n\nhunter2").secureTitleSuggestion, "Router")
        XCTAssertEqual(Note(markdown: "hunter2").secureTitleSuggestion, "", "A lone line may be the secret")
        XCTAssertEqual(Note(markdown: "hunter2\nmore").secureTitleSuggestion, "", "Not a heading")
        XCTAssertEqual(Note(markdown: "# hunter2").secureTitleSuggestion, "", "A heading alone may be the secret")
        XCTAssertEqual(Note(markdown: "#hunter2\nmore").secureTitleSuggestion, "", "Not a heading without a space")
        XCTAssertEqual(Note(markdown: "## Wi-Fi\r\npassword").secureTitleSuggestion, "Wi-Fi", "CRLF lines")
        XCTAssertEqual(Note(markdown: "####### Seven\nmore").secureTitleSuggestion, "")
    }

    func testTextAdoptedFromOutsideNeverComesBackAfterTheNoteBecomesSecure() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StowSecureNoteTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = StateRepository(url: root.appendingPathComponent("state.json"))
        var state = try await repository.load()
        let note = Note(markdown: "Plain text")
        state.notes = [note]
        try await repository.save(state)
        let outside = "synthetic-outside-\(UUID().uuidString)"
        try Data(outside.utf8).write(to: await repository.noteFileURL(id: note.id), options: .atomic)
        let adopted = try await repository.saveMerging(state)
        XCTAssertEqual(adopted.state.notes.first?.markdown, outside, "The outside edit is adopted")

        // The note becomes secure before the app takes in the adopted text.
        state.notes[0].secure = SecureNote(title: "Synthetic")
        state.notes[0].markdown = ""
        let result = try await repository.saveMerging(state)
        XCTAssertFalse(result.state.notes.contains { $0.markdown.contains(outside) }, "No copy holds the text")
        let files = try FileManager.default.contentsOfDirectory(
            at: root.appendingPathComponent("notes"), includingPropertiesForKeys: nil)
        for file in files { XCTAssertNil(try Data(contentsOf: file).range(of: Data(outside.utf8)), file.lastPathComponent) }
    }

    func testTheMemoryStoreKeepsSecretsByNote() throws {
        let store = InMemorySecretStore()
        let id = UUID()
        try store.setSecret("synthetic-secret", for: id)
        XCTAssertEqual(try store.secret(for: id), "synthetic-secret")
        try store.removeSecret(for: id)
        XCTAssertNil(try store.secret(for: id))
        XCTAssertNoThrow(try store.removeSecret(for: id), "Removing a missing secret succeeds")
    }
}
