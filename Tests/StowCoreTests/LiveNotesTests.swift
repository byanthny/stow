import Foundation
import XCTest

@testable import StowCore

@MainActor
final class LiveNotesTests: XCTestCase {
    private let time = Date(timeIntervalSince1970: 1_700_000_000)
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "StowLiveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func state(_ source: String = "# original\r\n\r\nUnicode e\u{0301} 🐈\r\n") -> AppState {
        var value = AppState()
        value.notes = [
            .init(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, markdown: source,
                pullRequest: .init(owner: "synthetic", repository: "live", number: 1),
                createdAt: time, updatedAt: time)
        ]
        return value
    }
    private func legacyData(_ state: AppState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        var legacy = state
        legacy.schemaVersion = 1
        return try encoder.encode(legacy)
    }

    func testV1MigrationBacksUpExactOriginalBeforePublishingMetadataOnlyIndex() async throws {
        let root = try directory()
        let url = root.appendingPathComponent("state.json")
        let original = state()
        let bytes = try legacyData(original)
        try bytes.write(to: url)
        let repository = StateRepository(url: url)
        let loaded = try await repository.load()
        XCTAssertEqual(loaded, original)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        try await repository.save(loaded)
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let backup = try XCTUnwrap(files.first { $0.lastPathComponent.hasSuffix(".backup") })
        XCTAssertEqual(try Data(contentsOf: backup), bytes)
        let mode = (try FileManager.default.attributesOfItem(atPath: backup.path)[.posixPermissions] as! NSNumber)
            .intValue
        XCTAssertEqual(mode & 0o777, 0o600)
        let index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(index["schemaVersion"] as? Int, 2)
        let metadata = try XCTUnwrap(index["metadata"] as? [String: Any])
        let notes = try XCTUnwrap(metadata["notes"] as? [[String: Any]])
        XCTAssertEqual(notes[0]["markdown"] as? String, "")
        let sourceURL = await repository.noteFileURL(id: original.notes[0].id)
        XCTAssertEqual(try Data(contentsOf: sourceURL), Data(original.notes[0].markdown.utf8))
        let reloaded = try await StateRepository(url: url).load()
        XCTAssertEqual(reloaded, original)
    }

    func testExternalCleanEditAndAtomicReplacementAreAdopted() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = state("original")
        try await repository.save(original)
        let sourceURL = await repository.noteFileURL(id: original.notes[0].id)
        try Data("external 🐈\r\n".utf8).write(to: sourceURL, options: .atomic)
        let result = try await repository.saveMerging(original)
        XCTAssertEqual(result.state.notes[0].markdown, "external 🐈\r\n")
        XCTAssertTrue(result.conflictNoteIDs.isEmpty)
        let loaded = try await StateRepository(url: url).load()
        XCTAssertEqual(loaded.notes[0].markdown, "external 🐈\r\n")
    }

    func testOnlyFilesChangedOutsideTheRepositoryDifferFromItsRecord() async throws {
        let root = try directory()
        let url = root.appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let files = repository.noteFiles
        var local = state("first")
        try await repository.save(local)
        let notes = await repository.notesDirectory
        XCTAssertTrue(files.match(notes), "A file the repository wrote")
        local.notes[0].markdown = "second"
        local.notes.append(Note(markdown: "another"))
        local = try await repository.saveMerging(local).state
        XCTAssertTrue(files.match(notes), "Files the repository rewrote and added")
        try Data("ignored".utf8).write(to: notes.appendingPathComponent("ordinary-name.md"))
        XCTAssertTrue(files.match(notes), "A file the repository doesn't manage")

        let source = await repository.noteFileURL(id: local.notes[0].id)
        try Data("second, edited outside".utf8).write(to: source)
        XCTAssertFalse(files.match(notes), "An edit in place")
        local = try await repository.saveMerging(local).state
        XCTAssertTrue(files.match(notes), "A file the repository read")
        try Data("second, edited OUTSIDE".utf8).write(to: source)
        XCTAssertFalse(files.match(notes), "An edit in place of the same size")
        local = try await repository.saveMerging(local).state
        try Data("replaced".utf8).write(to: source, options: .atomic)
        XCTAssertFalse(files.match(notes), "An atomic replacement")
        local = try await repository.saveMerging(local).state
        XCTAssertTrue(files.match(notes))

        let added = notes.appendingPathComponent("\(UUID().uuidString).md")
        try Data("added outside".utf8).write(to: added)
        XCTAssertFalse(files.match(notes), "A new file")
        local = try await repository.saveMerging(local).state
        XCTAssertTrue(files.match(notes))
        try FileManager.default.removeItem(at: added)
        XCTAssertFalse(files.match(notes), "A deleted file")
        local = try await repository.saveMerging(local).state
        XCTAssertTrue(files.match(notes))
        try await repository.saveAndClose(local, deletedNoteIDs: [local.notes[1].id])
        XCTAssertTrue(files.match(notes), "A file the repository deleted")

        let reloaded = StateRepository(url: url)
        _ = try await reloaded.load()
        XCTAssertTrue(reloaded.noteFiles.match(notes), "Files a load read")
        try FileManager.default.removeItem(at: notes)
        XCTAssertFalse(reloaded.noteFiles.match(notes), "A missing notes folder")
    }

    func testMatchingAMissingNotesFolderCreatesNothing() throws {
        let root = try directory()
        let notes = root.appendingPathComponent("notes", isDirectory: true)
        let files = NoteFileSignatures()
        XCTAssertFalse(files.match(notes))
        XCTAssertFalse(FileManager.default.fileExists(atPath: notes.path), "Matching created the notes folder")
        let elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: notes, withDestinationURL: elsewhere)
        XCTAssertFalse(files.match(notes), "A link in place of the notes folder")
    }

    func testAFailedSaveClearsTheRecord() async throws {
        let root = try directory()
        let repository = StateRepository(url: root.appendingPathComponent("state.json"))
        var local = state("first")
        try await repository.save(local)
        let notes = await repository.notesDirectory
        XCTAssertTrue(repository.noteFiles.match(notes))
        // The note is written, then the index can't be.
        local.notes[0].markdown = "written before the index failed"
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        do {
            _ = try await repository.saveMerging(local)
            XCTFail("The save succeeded")
        } catch {}
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let source = await repository.noteFileURL(id: local.notes[0].id)
        XCTAssertEqual(try Data(contentsOf: source), Data(local.notes[0].markdown.utf8))
        XCTAssertFalse(repository.noteFiles.match(notes), "The file a failed save wrote starts no merge")
        _ = try await repository.saveMerging(local)
        XCTAssertTrue(repository.noteFiles.match(notes))
    }

    func testARestoreReplacesTheRecord() async throws {
        let repository = StateRepository(url: try directory().appendingPathComponent("state.json"))
        try await repository.save(state("before the restore"))
        let previous = await repository.notesDirectory
        _ = try await repository.restore(state("restored"))
        let restored = await repository.notesDirectory
        XCTAssertNotEqual(restored, previous)
        XCTAssertTrue(repository.noteFiles.match(restored), "The restored files")
        XCTAssertFalse(repository.noteFiles.match(previous), "The files before the restore")
    }

    func testARecoveryClearsTheRecord() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        try await repository.save(state("before the recovery"))
        let notes = await repository.notesDirectory
        try Data("damaged".utf8).write(to: url)
        try await repository.recoverByBackingUp()
        XCTAssertFalse(FileManager.default.fileExists(atPath: notes.path))
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: false)
        XCTAssertTrue(repository.noteFiles.match(notes), "Files from before the recovery are still recorded")
    }

    func testARecoveryMovesTheNotesFolderWithEveryNoteInIt() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        try await repository.save(state("before the recovery"))
        let file = await repository.noteFileURL(id: state().notes[0].id)
        let damaged = Data("damaged".utf8)
        try damaged.write(to: url)
        let recovery = try await repository.recoverByBackingUp()
        let kept = try XCTUnwrap(recovery.notesBackup).appendingPathComponent(file.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: kept), Data("before the recovery".utf8))
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(recovery.backup)), damaged)
    }

    func testARecoveryNamesTheFoldersOfRestoredBackups() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        try await repository.save(state("before the restore"))
        _ = try await repository.restore(state("restored"))
        let restored = await repository.notesDirectory
        try Data("damaged".utf8).write(to: url)
        let recovery = try await StateRepository(url: url).recoverByBackingUp()
        XCTAssertEqual(recovery.otherNotes.map(\.lastPathComponent), [restored.lastPathComponent])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: restored.path).count, 1)
    }

    func testARecoveryThatCannotMakeItsBackupChangesNothing() async throws {
        let root = try directory()
        let url = root.appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = threeNotes()
        try await repository.save(original)
        let damaged = await repository.noteFileURL(id: original.notes[1].id)
        try Data([0xFF]).write(to: damaged)
        let reopened = StateRepository(url: url)
        await assertThrows(.unreadableNotes([damaged.lastPathComponent])) { _ = try await reopened.load() }
        let before = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        await assertThrows(.recoveryFailed) { _ = try await reopened.recoverByBackingUp() }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), before)
        let recovery = try await reopened.recoverByBackingUp()
        XCTAssertEqual(recovery.state?.notes.map(\.markdown), ["first", "third"])
    }

    func testARecoveryThatCannotMoveALockedFileChangesNothing() async throws {
        let root = try directory()
        let url = root.appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = threeNotes()
        try await repository.save(original)
        let folder = await repository.notesDirectory
        let damaged = original.notes.prefix(2).map { folder.appendingPathComponent("\($0.id.uuidString).md") }
        for file in damaged { try Data([0xFF]).write(to: file) }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: damaged[1].path)
        addTeardownBlock { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: damaged[1].path) }
        func names() throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted() }
        let before = try names()
        let reopened = StateRepository(url: url)
        await assertThrows(.recoveryFailed) { _ = try await reopened.recoverByBackingUp() }
        XCTAssertEqual(try names(), before)
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: damaged[1].path)
        let recovery = try await reopened.recoverByBackingUp()
        XCTAssertEqual(recovery.state?.notes.map(\.markdown), ["third"])
    }

    func testFailedSavesKeepOneCopyOfAnOutsideEdit() async throws {
        for secure in [false, true] {
            let url = try directory().appendingPathComponent("state.json")
            let repository = StateRepository(url: url)
            var typed = state("one")
            if secure { typed.notes = [Note(secure: SecureNote(title: "Synthetic")), Note(markdown: "other")] }
            try await repository.save(typed)
            let file = await repository.noteFileURL(id: typed.notes[0].id)
            try Data("outside".utf8).write(to: file)
            // The copy of the outside text is written, then the note's file or the index can't be.
            let locked = secure ? url : file
            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked.path)
            addTeardownBlock { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path) }
            for attempt in 1...3 {
                typed.notes[secure ? 1 : 0].markdown = "typed \(attempt)"
                await assertThrows(.unwritable) { _ = try await repository.saveMerging(typed) }
            }
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path)
            let saved = try await repository.saveMerging(typed).state.notes.map(\.markdown).sorted()
            XCTAssertEqual(saved, secure ? ["", "outside", "typed 3"] : ["outside", "typed 3"])
        }
    }

    func testANoteFileIsDeletedOnlyOnceTheIndexIsWritten() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        var notes = threeNotes()
        try await repository.save(notes)
        let removed = notes.notes.removeLast().id
        let file = await repository.noteFileURL(id: removed)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }
        do {
            _ = try await repository.saveMerging(notes, deletedNoteIDs: [removed])
            XCTFail("The index can't be written")
        } catch { XCTAssertEqual(error as? StateError, .unwritable) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
        _ = try await repository.saveMerging(notes, deletedNoteIDs: [removed])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testCleanExternalAdoptionSurvivesStaleQuitSnapshot() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = state("A")
        try await repository.save(original)
        let sourceURL = await repository.noteFileURL(id: original.notes[0].id)
        try Data("B".utf8).write(to: sourceURL, options: .atomic)
        let adopted = try await repository.saveMerging(original)
        XCTAssertEqual(adopted.state.notes[0].markdown, "B")
        try await repository.saveAndClose(original)
        let loaded = try await StateRepository(url: url).load()
        XCTAssertEqual(loaded.notes.map(\.markdown), ["B"])
    }

    func testReopenAllowsSavingAfterSaveAndClose() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let a = state("A")
        try await repository.saveAndClose(a)
        let b = state("B")
        try await repository.save(b)
        let closed = try await StateRepository(url: url).load()
        XCTAssertEqual(closed.notes.map(\.markdown), ["A"])
        await repository.reopen()
        try await repository.save(b)
        let loaded = try await repository.load()
        XCTAssertEqual(loaded.notes.map(\.markdown), ["B"])
    }

    func testNewLocalEditBeforeAdoptionAcknowledgementPreservesAdoptedSourceAsConflict() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = state("A")
        try await repository.save(original)
        let sourceURL = await repository.noteFileURL(id: original.notes[0].id)
        try Data("B".utf8).write(to: sourceURL, options: .atomic)
        _ = try await repository.saveMerging(original)
        var newerLocal = original
        newerLocal.notes[0].markdown = "C"
        let merged = try await repository.saveMerging(newerLocal)
        XCTAssertEqual(Set(merged.state.notes.map(\.markdown)), ["B", "C"])
        XCTAssertEqual(merged.conflictNoteIDs.count, 1)
        try await repository.saveAndClose(newerLocal)
        let loaded = try await StateRepository(url: url).load()
        XCTAssertEqual(Set(loaded.notes.map(\.markdown)), ["B", "C"])
    }

    func testRepeatedExternalAdoptionKeepsOriginalCallerBaselineUntilAcknowledged() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = state("A")
        try await repository.save(original)
        let sourceURL = await repository.noteFileURL(id: original.notes[0].id)
        try Data("B".utf8).write(to: sourceURL, options: .atomic)
        _ = try await repository.saveMerging(original)
        try Data("C".utf8).write(to: sourceURL, options: .atomic)
        let latest = try await repository.saveMerging(original)
        XCTAssertEqual(latest.state.notes.map(\.markdown), ["C"])
        try await repository.saveAndClose(original)
        let loaded = try await StateRepository(url: url).load()
        XCTAssertEqual(loaded.notes.map(\.markdown), ["C"])
    }

    func testV1CollisionWithExistingMarkdownPreservesBothBodiesAsCanonicalNotes() async throws {
        let root = try directory()
        let url = root.appendingPathComponent("state.json")
        let original = state("legacy body")
        let originalBytes = try legacyData(original)
        try originalBytes.write(to: url)
        let notesDirectory = root.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: notesDirectory, withIntermediateDirectories: false)
        try Data("pre-existing Markdown body".utf8).write(
            to: notesDirectory.appendingPathComponent("\(original.notes[0].id.uuidString).md"))
        let repository = StateRepository(url: url)
        let loaded = try await repository.load()
        XCTAssertEqual(loaded.notes.first { $0.id == original.notes[0].id }?.markdown, "legacy body")
        XCTAssertEqual(Set(loaded.notes.map(\.markdown)), ["legacy body", "pre-existing Markdown body"])
        try await repository.save(loaded)
        let restarted = try await StateRepository(url: url).load()
        XCTAssertEqual(Set(restarted.notes.map(\.markdown)), ["legacy body", "pre-existing Markdown body"])
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let backup = try XCTUnwrap(files.first { $0.lastPathComponent.hasSuffix(".backup") })
        XCTAssertEqual(try Data(contentsOf: backup), originalBytes)
    }

    func testSimultaneousEditsKeepBothAndUnacknowledgedConflictSurvivesStaleQuitSnapshot() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = state("baseline")
        try await repository.save(original)
        let sourceURL = await repository.noteFileURL(id: original.notes[0].id)
        try Data("external version".utf8).write(to: sourceURL, options: .atomic)
        var local = original
        local.notes[0].markdown = "local version"
        let merged = try await repository.saveMerging(local)
        XCTAssertEqual(merged.conflictNoteIDs.count, 1)
        XCTAssertEqual(merged.state.notes.count, 2)
        XCTAssertEqual(merged.state.notes.first { $0.id == original.notes[0].id }?.markdown, "local version")
        let conflict = try XCTUnwrap(merged.state.notes.first { $0.id == merged.conflictNoteIDs[0] })
        XCTAssertEqual(conflict.markdown, "external version")
        XCTAssertEqual(conflict.pullRequest, original.notes[0].pullRequest)
        try await repository.saveAndClose(local)
        let reloaded = try await StateRepository(url: url).load()
        XCTAssertEqual(Set(reloaded.notes.map(\.markdown)), ["local version", "external version"])
    }

    func testCleanExternalDeletionRemovesNoteButDirtyDeletionRetainsUnsavedEdits() async throws {
        for dirty in [false, true] {
            let url = try directory().appendingPathComponent("state.json")
            let repository = StateRepository(url: url)
            var incoming = state("baseline")
            try await repository.save(incoming)
            let sourceURL = await repository.noteFileURL(id: incoming.notes[0].id)
            try FileManager.default.removeItem(at: sourceURL)
            if dirty { incoming.notes[0].markdown = "unsaved local edit" }
            let result = try await repository.saveMerging(incoming)
            if dirty {
                XCTAssertEqual(result.state.notes[0].markdown, "unsaved local edit")
                XCTAssertEqual(result.conflictNoteIDs, [incoming.notes[0].id])
                XCTAssertEqual(try Data(contentsOf: sourceURL), Data("unsaved local edit".utf8))
            } else {
                XCTAssertTrue(result.state.notes.isEmpty)
                XCTAssertEqual(result.externallyDeletedIDs, [incoming.notes[0].id])
                XCTAssertFalse(FileManager.default.fileExists(atPath: sourceURL.path))
            }
        }
    }

    func testExplicitDeletionCanRemoveUnacknowledgedConflictAfterMetadataCommit() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        var local = state("baseline")
        try await repository.save(local)
        let sourceURL = await repository.noteFileURL(id: local.notes[0].id)
        try Data("external".utf8).write(to: sourceURL, options: .atomic)
        local.notes[0].markdown = "local"
        let merged = try await repository.saveMerging(local)
        let conflictID = try XCTUnwrap(merged.conflictNoteIDs.first)
        try await repository.saveAndClose(local, deletedNoteIDs: [conflictID])
        let loaded = try await StateRepository(url: url).load()
        XCTAssertEqual(loaded.notes.count, 1)
        XCTAssertEqual(loaded.notes[0].markdown, "local")
    }

    func testUUIDOrphanRecoveredAndArbitraryFilenamesIgnored() async throws {
        let root = try directory()
        let url = root.appendingPathComponent("state.json")
        let directory = root.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let id = UUID()
        try Data("recovered orphan".utf8).write(to: directory.appendingPathComponent("\(id.uuidString).md"))
        try Data("ignored".utf8).write(to: directory.appendingPathComponent("ordinary-name.md"))
        let repository = StateRepository(url: url)
        let loaded = try await repository.load()
        XCTAssertEqual(loaded.notes.map(\.id), [id])
        XCTAssertEqual(loaded.notes[0].markdown, "recovered orphan")
        try await repository.save(loaded)
        let again = try await StateRepository(url: url).load()
        XCTAssertEqual(again.notes.map(\.id), [id])
    }

    func testCoordinatedWriteRefusesSourceChangedAfterMergeRead() throws {
        let file = try directory().appendingPathComponent("note.md")
        let baseline = Data("baseline".utf8)
        let external = Data("external edit after merge read".utf8)
        try external.write(to: file)
        XCTAssertThrowsError(
            try LiveNoteIO.write(
                Data("local".utf8), to: file,
                expectedData: baseline, checkExpected: true)
        ) {
            XCTAssertEqual($0 as? StateError, .unwritable)
        }
        XCTAssertEqual(try Data(contentsOf: file), external)
    }

    func testMalformedUTF8GatesOverwriteAndPreservesIndexAndSource() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = state("baseline")
        try await repository.save(original)
        let index = try Data(contentsOf: url)
        let sourceURL = await repository.noteFileURL(id: original.notes[0].id)
        let invalid = Data([0xFF, 0xFE])
        try invalid.write(to: sourceURL)
        do {
            _ = try await repository.saveMerging(original)
            XCTFail("Expected invalid UTF8")
        } catch { XCTAssertEqual(error as? StateError, .unreadableNotes([sourceURL.lastPathComponent])) }
        do {
            try await repository.save(original)
            XCTFail("Expected invalid UTF8 again")
        } catch { XCTAssertEqual(error as? StateError, .unreadableNotes([sourceURL.lastPathComponent])) }
        XCTAssertEqual(try Data(contentsOf: url), index)
        XCTAssertEqual(try Data(contentsOf: sourceURL), invalid)

        // Once the file is right again, so is saving.
        try Data("baseline".utf8).write(to: sourceURL)
        var edited = original
        edited.notes[0].markdown = "typed meanwhile"
        try await repository.save(edited)
        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), "typed meanwhile")
    }

    func testSymlinkSourceAndDirectoryAreRefusedWithoutChangingTarget() async throws {
        for replaceDirectory in [false, true] {
            let root = try directory()
            let url = root.appendingPathComponent("state.json")
            let repository = StateRepository(url: url)
            let original = state("baseline")
            try await repository.save(original)
            let index = try Data(contentsOf: url)
            let target = root.appendingPathComponent("target")
            if replaceDirectory {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
                let notesDirectory = await repository.notesDirectory
                try FileManager.default.removeItem(at: notesDirectory)
                try FileManager.default.createSymbolicLink(at: notesDirectory, withDestinationURL: target)
            } else {
                try Data("untouched target".utf8).write(to: target)
                let sourceURL = await repository.noteFileURL(id: original.notes[0].id)
                try FileManager.default.removeItem(at: sourceURL)
                try FileManager.default.createSymbolicLink(at: sourceURL, withDestinationURL: target)
            }
            do {
                _ = try await repository.saveMerging(original)
                XCTFail("Expected symlink refusal")
            } catch {
                let file = "\(original.notes[0].id.uuidString).md"
                XCTAssertEqual(error as? StateError, replaceDirectory ? .unreadable : .unreadableNotes([file]))
            }
            XCTAssertEqual(try Data(contentsOf: url), index)
            if !replaceDirectory { XCTAssertEqual(try Data(contentsOf: target), Data("untouched target".utf8)) }
        }
    }

    func testMissingWholeNotesDirectoryDoesNotDeleteEveryNoteOrReplaceIndex() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = state("baseline")
        try await repository.save(original)
        let index = try Data(contentsOf: url)
        let notesDirectory = await repository.notesDirectory
        try FileManager.default.moveItem(at: notesDirectory, to: notesDirectory.appendingPathExtension("moved"))
        do {
            _ = try await repository.saveMerging(original)
            XCTFail("Expected missing directory")
        } catch { XCTAssertEqual(error as? StateError, .unreadable) }
        XCTAssertEqual(try Data(contentsOf: url), index)
        XCTAssertFalse(FileManager.default.fileExists(atPath: notesDirectory.path))
        do {
            _ = try await StateRepository(url: url).load()
            XCTFail("Expected missing directory on restart")
        } catch { XCTAssertEqual(error as? StateError, .notesMissing) }

        try FileManager.default.moveItem(at: notesDirectory.appendingPathExtension("moved"), to: notesDirectory)
        var edited = original
        edited.notes[0].markdown = "typed meanwhile"
        try await repository.save(edited)
        let saved = try await StateRepository(url: url).load()
        XCTAssertEqual(saved.notes.map(\.markdown), ["typed meanwhile"], "Saving works once the folder is back")
    }

    func testANotesFolderThatComesBackEmptyGetsEveryNoteAgain() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        var notes = threeNotes()
        try await repository.save(notes)
        let folder = await repository.notesDirectory
        try FileManager.default.moveItem(at: folder, to: folder.appendingPathExtension("moved"))
        for _ in 0..<2 { await assertUnreadable { try await repository.saveMerging(notes) } }

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        notes.notes[1].markdown = "typed meanwhile"
        let result = try await repository.saveMerging(notes)
        XCTAssertEqual(result.externallyDeletedIDs, [])
        XCTAssertEqual(result.conflictNoteIDs, [])
        XCTAssertEqual(result.state.notes, notes.notes)
        let saved = try await StateRepository(url: url).load()
        XCTAssertEqual(saved.notes.map(\.markdown), ["first", "typed meanwhile", "third"])
        XCTAssertEqual(saved.notes.map(\.pullRequest), notes.notes.map(\.pullRequest), "Links stay")
    }

    func testANotesFolderThatComesBackFileByFileKeepsEveryNote() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let notes = threeNotes()
        try await repository.save(notes)
        let folder = await repository.notesDirectory
        let moved = folder.appendingPathExtension("moved")
        try FileManager.default.moveItem(at: folder, to: moved)
        await assertUnreadable { try await repository.saveMerging(notes) }

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        for note in notes.notes.reversed() {
            let file = "\(note.id.uuidString).md"
            let source = try Data(contentsOf: moved.appendingPathComponent(file))
            try source.write(to: folder.appendingPathComponent(file), options: .atomic)
            let result = try await repository.saveMerging(notes)
            XCTAssertEqual(result.externallyDeletedIDs, [])
            XCTAssertEqual(result.conflictNoteIDs, [])
            XCTAssertEqual(result.state.notes, notes.notes)
        }
        let saved = try await StateRepository(url: url).load()
        XCTAssertEqual(saved.notes.map(\.markdown), ["first", "second", "third"])
        XCTAssertEqual(saved.notes.map(\.pullRequest), notes.notes.map(\.pullRequest), "Links stay")

        // With the folder back, deleting one file deletes its note again.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("\(notes.notes[2].id.uuidString).md"))
        let result = try await repository.saveMerging(notes)
        XCTAssertEqual(result.externallyDeletedIDs, [notes.notes[2].id])
        XCTAssertEqual(result.state.notes, Array(notes.notes.prefix(2)))
    }

    func testANotesFolderReplacedBetweenSavesKeepsEveryNote() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let notes = threeNotes()
        try await repository.save(notes)
        // No save runs while the folder is away.
        _ = try await replaceFolder(of: repository)
        let result = try await repository.saveMerging(notes)
        XCTAssertEqual(result.externallyDeletedIDs, [])
        XCTAssertEqual(result.state.notes, notes.notes)
        let saved = try await StateRepository(url: url).load()
        XCTAssertEqual(saved.notes.map(\.markdown), ["first", "second", "third"])
    }

    func testADeletedFileDeletesItsNoteInEveryFolderStowKnows() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let notes = threeNotes()
        func deletesItsNote(_ repository: StateRepository, _ step: String) async throws {
            let id = notes.notes[2].id
            try FileManager.default.removeItem(at: await repository.noteFileURL(id: id))
            let result = try await repository.saveMerging(notes)
            XCTAssertEqual(result.externallyDeletedIDs, [id], step)
            try await repository.save(result.state)
            try await repository.save(notes)
        }
        try await repository.save(notes)
        try await deletesItsNote(repository, "The folder the first save made")
        let reopened = StateRepository(url: url)
        _ = try await reopened.load()
        try await deletesItsNote(reopened, "The folder a load read")
        _ = try await reopened.restore(notes)
        try await deletesItsNote(reopened, "The folder a restore made")
        try Data("damaged".utf8).write(to: url)
        try await reopened.recoverByBackingUp()
        try await reopened.save(notes)
        try await deletesItsNote(reopened, "The folder made after a recovery")
    }

    func testANotesFolderReplacedWhileStowWasClosedIsNotRead() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let notes = threeNotes()
        try await repository.save(notes)
        let index = try Data(contentsOf: url)
        let folder = await repository.notesDirectory
        let moved = try await replaceFolder(of: repository)
        await assertThrows(.notesMissing) { _ = try await StateRepository(url: url).load() }
        XCTAssertEqual(try Data(contentsOf: url), index)

        // A copy of the whole folder is another folder with every note.
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.copyItem(at: moved, to: folder)
        let reopened = StateRepository(url: url)
        let loaded = try await reopened.load()
        XCTAssertEqual(loaded.notes, notes.notes)

        // Once Stow has saved there, a file deleted while it's closed deletes its note.
        try await reopened.save(loaded)
        try FileManager.default.removeItem(at: await reopened.noteFileURL(id: notes.notes[1].id))
        let after = try await StateRepository(url: url).load()
        XCTAssertEqual(after.notes.map(\.markdown), ["first", "third"])
    }

    func testAnOldCopyThatComesBackOverNewerTextIsKeptAsACopy() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        var notes = threeNotes()
        try await repository.save(notes)
        let moved = try await replaceFolder(of: repository)
        let id = notes.notes[1].id
        notes.notes[1].markdown = "typed while the folder was away"
        _ = try await repository.saveMerging(notes)

        let file = await repository.noteFileURL(id: id)
        let old = try Data(contentsOf: moved.appendingPathComponent(file.lastPathComponent))
        try old.write(to: file, options: .atomic)
        let result = try await repository.saveMerging(notes)
        XCTAssertEqual(result.state.notes.first { $0.id == id }?.markdown, "typed while the folder was away")
        let copy = try XCTUnwrap(result.conflictNoteIDs.first)
        XCTAssertEqual(result.state.notes.first { $0.id == copy }?.markdown, "second")

        // An edit made outside later is read as usual.
        try Data("edited outside".utf8).write(to: file, options: .atomic)
        let edited = try await repository.saveMerging(result.state)
        XCTAssertEqual(edited.conflictNoteIDs, [])
        XCTAssertEqual(edited.state.notes.first { $0.id == id }?.markdown, "edited outside")
    }

    func testANoteDeletedOrMadeSecureWhileTheFolderIsAwayStaysSo() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        var notes = threeNotes()
        try await repository.save(notes)
        let moved = try await replaceFolder(of: repository)
        let (deleted, secured) = (notes.notes[1].id, notes.notes[2].id)
        notes.notes[2].secure = SecureNote(title: "Synthetic")
        notes.notes[2].markdown = ""
        notes.notes.remove(at: 1)
        _ = try await repository.saveMerging(notes, deletedNoteIDs: [deleted])
        for id in [deleted, secured] {
            let file = await repository.noteFileURL(id: id)
            let old = try Data(contentsOf: moved.appendingPathComponent(file.lastPathComponent))
            try old.write(to: file, options: .atomic)
        }
        let result = try await repository.saveMerging(notes)
        XCTAssertEqual(result.state.notes, notes.notes)
        XCTAssertEqual(result.conflictNoteIDs, [])
        let deletedFile = await repository.noteFileURL(id: deleted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: deletedFile.path))
        let securedFile = await repository.noteFileURL(id: secured)
        XCTAssertEqual(try Data(contentsOf: securedFile), Data())

        // Put back a second time, the deleted note's file was meant to come back.
        try Data("second".utf8).write(to: deletedFile, options: .atomic)
        let returned = try await repository.saveMerging(notes)
        XCTAssertEqual(returned.state.notes.first { $0.id == deleted }?.markdown, "second")
    }

    func testRecoveryWithoutTheNotesFolderKeepsSettingsAndSecureNotes() async throws {
        for hasEmptyFolder in [false, true] {
            let url = try directory().appendingPathComponent("state.json")
            let repository = StateRepository(url: url)
            var original = threeNotes()
            let secure = Note(secure: SecureNote(title: "Synthetic"), createdAt: time, updatedAt: time)
            original.notes.append(secure)
            original.secretScope = UUID()
            original.collapsedSections = ["synthetic"]
            try await repository.save(original)
            let index = try Data(contentsOf: url)
            let folder = await repository.notesDirectory
            let moved = try await replaceFolder(of: repository)
            if !hasEmptyFolder { try FileManager.default.removeItem(at: folder) }

            let reopened = StateRepository(url: url)
            await assertThrows(.notesMissing) { _ = try await reopened.load() }
            let recovery = try await reopened.recoverByBackingUp()
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(recovery.backup)), index)
            let state = try XCTUnwrap(recovery.state)
            XCTAssertEqual(state.notes, [secure])
            XCTAssertEqual(state.secretScope, original.secretScope)
            XCTAssertEqual(state.collapsedSections, ["synthetic"])
            try await reopened.save(state)
            let saved = try await StateRepository(url: url).load()
            XCTAssertEqual(saved.notes, [secure])
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: moved.path).count, 4)
        }
    }

    func testRecoveryFromADamagedNoteFileKeepsEveryOtherNote() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = threeNotes()
        try await repository.save(original)
        let damaged = await repository.noteFileURL(id: original.notes[1].id)
        let bytes = Data([0xFF, 0xFE])
        try bytes.write(to: damaged)
        let reopened = StateRepository(url: url)
        await assertThrows(.unreadableNotes([damaged.lastPathComponent])) { _ = try await reopened.load() }
        let recovery = try await reopened.recoverByBackingUp()
        XCTAssertEqual(recovery.state?.notes.map(\.markdown), ["first", "third"])
        let aside = try XCTUnwrap(recovery.notesBackup)
        XCTAssertEqual(aside.deletingLastPathComponent().path, url.deletingLastPathComponent().path)
        XCTAssertEqual(try Data(contentsOf: aside.appendingPathComponent(damaged.lastPathComponent)), bytes)
    }

    func testEveryUnreadableNoteFileIsNamedAndOpensOnceItIsFixed() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = threeNotes()
        try await repository.save(original)
        let folder = await repository.notesDirectory
        let files = [0, 2].map { folder.appendingPathComponent("\(original.notes[$0].id.uuidString).md") }
        try Data("caf\u{e9}".unicodeScalars.map { UInt8($0.value) }).write(to: files[0])
        try Data(count: MarkdownTransfer.maximumNoteByteCount + 1).write(to: files[1])
        let names = files.map(\.lastPathComponent).sorted()
        await assertThrows(.unreadableNotes(names)) { _ = try await StateRepository(url: url).load() }
        let message = StateError.unreadableNotes(names).localizedDescription
        for name in names { XCTAssertTrue(message.contains(name)) }

        try Data("first".utf8).write(to: files[0])
        try Data("third".utf8).write(to: files[1])
        let loaded = try await StateRepository(url: url).load()
        XCTAssertEqual(loaded.notes.map(\.markdown), ["first", "second", "third"])
    }

    func testSavesThatFailAddNoNotesAndBringNoTextBack() async throws {
        let root = try directory()
        let url = root.appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        var typed = state("one")
        try await repository.save(typed)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path) }
        // The note's file can still be written, but the index can't.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        for text in ["one two", "one two three", "one"] {
            typed.notes[0].markdown = text
            await assertThrows(.unwritable) { _ = try await repository.saveMerging(typed) }
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let result = try await repository.saveMerging(typed)
        XCTAssertEqual(result.state.notes.map(\.markdown), ["one"])
        XCTAssertEqual(result.conflictNoteIDs, [])
        let loaded = try await StateRepository(url: url).load()
        XCTAssertEqual(loaded.notes.map(\.markdown), ["one"])
    }

    func testADeletedNoteWhoseFileIsLockedHoldsUpNoOtherNote() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        var notes = threeNotes()
        try await repository.save(notes)
        let locked = await repository.noteFileURL(id: notes.notes[2].id)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path) }
        let removed = notes.notes.removeLast().id
        notes.notes[0].markdown = "typed"
        for _ in 0..<2 {
            let result = try await repository.saveMerging(notes, deletedNoteIDs: [removed])
            XCTAssertEqual(result.state.notes.map(\.markdown), ["typed", "second"])
        }
        // A later save, which no longer names it, neither brings it back nor gives up on its file.
        var result = try await repository.saveMerging(notes)
        XCTAssertEqual(result.state.notes.count, 2)
        XCTAssertTrue(repository.noteFiles.match(locked.deletingLastPathComponent()), "It starts no save of its own")
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path)
        result = try await repository.saveMerging(notes)
        XCTAssertEqual(result.state.notes.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: locked.path))
    }

    func testANoteOverTheLimitSaysSo() async throws {
        let repository = StateRepository(url: try directory().appendingPathComponent("state.json"))
        let long = state(String(repeating: "a", count: MarkdownTransfer.maximumNoteByteCount + 1))
        await assertThrows(.noteTooLarge) { try await repository.save(long) }
    }

    /// Moves the notes folder away and puts an empty one in its place. Gives the folder moved.
    private func replaceFolder(of repository: StateRepository) async throws -> URL {
        let folder = await repository.notesDirectory
        let moved = folder.appendingPathExtension("moved")
        try FileManager.default.moveItem(at: folder, to: moved)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return moved
    }

    private func assertThrows(
        _ expected: StateError, file: StaticString = #filePath, line: UInt = #line, _ work: () async throws -> Void
    ) async {
        do {
            try await work()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch { XCTAssertEqual(error as? StateError, expected, file: file, line: line) }
    }

    /// Three notes, the first with a link.
    private func threeNotes() -> AppState {
        var value = state("first")
        for source in ["second", "third"] {
            value.notes.append(.init(id: UUID(), markdown: source, createdAt: time, updatedAt: time))
        }
        return value
    }

    private func assertUnreadable(
        _ save: () async throws -> LiveSaveResult, file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await save()
            XCTFail("Expected a missing folder", file: file, line: line)
        } catch { XCTAssertEqual(error as? StateError, .unreadable, file: file, line: line) }
    }

    func testRestorePublishesNewFolderAndPreservesOldFolderAndExactIndexBackup() async throws {
        let root = try directory()
        let url = root.appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let original = state("old source")
        try await repository.save(original)
        let oldIndex = try Data(contentsOf: url)
        let oldDirectory = await repository.notesDirectory
        let oldSourceURL = await repository.noteFileURL(id: original.notes[0].id)
        let replacement = state("restored source")
        let result = try await repository.restore(replacement)
        XCTAssertEqual(result.state, replacement)
        let newDirectory = await repository.notesDirectory
        XCTAssertNotEqual(newDirectory, oldDirectory)
        XCTAssertTrue(newDirectory.lastPathComponent.hasPrefix("notes-"))
        XCTAssertEqual(try Data(contentsOf: oldSourceURL), Data("old source".utf8))
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let backup = try XCTUnwrap(files.first { $0.lastPathComponent.contains("before-restore-") })
        XCTAssertEqual(try Data(contentsOf: backup), oldIndex)
        let restarted = StateRepository(url: url)
        let reloaded = try await restarted.load()
        XCTAssertEqual(reloaded, replacement)
        let reloadedDirectory = await restarted.notesDirectory
        XCTAssertEqual(reloadedDirectory, newDirectory)
    }

    /// Another editor saves between Stow's read of a note and its write.
    func testAnEditDuringASaveIsNotOverwritten() async throws {
        final class Editor: NSObject, NSFilePresenter, @unchecked Sendable {
            let presentedItemURL: URL?
            let presentedItemOperationQueue = OperationQueue()
            init(_ url: URL) { presentedItemURL = url }
            func relinquishPresentedItem(toWriter writer: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
                if let presentedItemURL { try? Data("edited outside".utf8).write(to: presentedItemURL) }
                writer(nil)
            }
        }
        let repository = StateRepository(url: try directory().appendingPathComponent("state.json"))
        var typed = state("original")
        try await repository.save(typed)
        let file = await repository.noteFileURL(id: typed.notes[0].id)
        let editor = Editor(file)
        NSFileCoordinator.addFilePresenter(editor)
        defer { NSFileCoordinator.removeFilePresenter(editor) }
        typed.notes[0].markdown = "typed"
        _ = try? await repository.saveMerging(typed)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "edited outside")
    }

    func testAFolderReplacedAfterARestoreIsNotReadAsDeletions() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        _ = try await repository.restore(state())
        let notes = await repository.notesDirectory
        try FileManager.default.moveItem(at: notes, to: url.deletingLastPathComponent().appendingPathComponent("away"))
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: false)
        do {
            _ = try await StateRepository(url: url).load()
            XCTFail("An empty folder in its place isn't read")
        } catch { XCTAssertEqual(error as? StateError, .notesMissing) }
    }

    func testUnsupportedRestoreAndUnsafeDirectoryPointerPreserveExistingData() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        try await repository.save(state("original"))
        let originalIndex = try Data(contentsOf: url)
        var unsupported = state("replacement")
        unsupported.schemaVersion = 999
        do {
            _ = try await repository.restore(unsupported)
            XCTFail("Expected unsupported restore")
        } catch { XCTAssertEqual(error as? StateError, .unsupportedVersion(999)) }
        XCTAssertEqual(try Data(contentsOf: url), originalIndex)
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: originalIndex) as? [String: Any])
        index["notesDirectoryName"] = "../outside"
        let malformed = try JSONSerialization.data(withJSONObject: index)
        try malformed.write(to: url)
        let unsafe = StateRepository(url: url)
        do {
            _ = try await unsafe.load()
            XCTFail("Expected unsafe pointer refusal")
        } catch { XCTAssertEqual(error as? StateError, .corrupt) }
        do {
            try await unsafe.save(state())
            XCTFail("Expected recovery gate")
        } catch { XCTAssertEqual(error as? StateError, .recoveryRequired) }
        XCTAssertEqual(try Data(contentsOf: url), malformed)
    }
}
