import Foundation
import XCTest

@testable import StowCore

@MainActor
final class PasteTests: XCTestCase {
    func testCanonicalURLAndOptionalText() {
        let reference = PullRequestReference(owner: "example", repository: "sample.repo", number: 42)
        XCTAssertEqual(parsePaste("https://github.com/example/sample.repo/pull/42"), .pin(reference, note: nil))
        XCTAssertEqual(
            parsePaste(
                " https://github.com/example/sample.repo/pull/42/?tab=files#discussion\n\nCheck this tomorrow. "),
            .pin(reference, note: "Check this tomorrow."))
        XCTAssertEqual(PullRequestReference.parse("https://GITHUB.com/example/sample.repo/pull/42/"), reference)
    }

    func testAWebLinkWithTextMakesALinkedNote() throws {
        let spec = try XCTUnwrap(WebLink("https://example.com/spec?v=2"))
        XCTAssertEqual(
            parsePaste(" https://example.com/spec?v=2\n\nRead before standup. "),
            .linkedNote(spec, note: "Read before standup."))
        for input in [
            "https://example.com/spec", "https://user@example.com/spec read", "ftp://example.com/spec read",
            "read https://example.com/spec", "https://example.com/a read https://example.com/b",
        ] {
            XCTAssertEqual(parsePaste(input), .note(input), input)
        }
    }

    func testALongUnbrokenPasteIsReadQuickly() {
        let started = ContinuousClock.now
        for text in [String(repeating: "a.", count: 40_000), String(repeating: "ab-", count: 40_000)] {
            XCTAssertEqual(parsePaste(text), .note(text))
        }
        XCTAssertLessThan(started.duration(to: .now), .seconds(5))
    }

    func testUnrecognizedAndAmbiguousPasteRemainsIntact() {
        let cases = [
            "a normal note", "", "https://github.com.evil.test/o/r/pull/1",
            "https://evil.github.com/o/r/pull/1", "http://github.com/o/r/pull/1",
            "https://github.com@evil.test/o/r/pull/1", "https://user@github.com/o/r/pull/1",
            "https://github.com:443/o/r/pull/1", "https://github.com/o/r/pull/0",
            "https://github.com/o/r/pull/-1", "https://github.com/o/r/pull/99999999999999999999999999",
            "https://github.com/o/r/issues/1", "please see https://github.com/o/r/pull/1",
            "https://github.com/o/r/pull/1\nhttps://github.com/o/r/pull/2",
            "https://github.com/o/r/pull/1 note https://example.test",
            "https://github.com/o/r/pull/1 note www.example.test",
            "https://github.com/o/r/pull/1/files", "https://github.com/o/r/pull/1,",
            "https://github.com/o/r%2Fother/pull/1", "https://github.com/o/../pull/1",
            "https://github.com/o/r/pull/2147483648",
            "https://github.com/o/\(String(repeating: "r", count: 101))/pull/1",
            "https://github.com/\(String(repeating: "o", count: 101))/r/pull/1",
        ]
        for input in cases { XCTAssertEqual(parsePaste(input), .note(input), input) }
    }
}

@MainActor
final class StateRepositoryTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "StowCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func state(_ markdown: String) -> AppState {
        var state = AppState()
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        state.notes = [
            .init(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, markdown: markdown,
                pullRequest: .init(owner: "fixture", repository: "synthetic", number: 6),
                createdAt: time, updatedAt: time)
        ]
        state.pins = [.init(owner: "fixture", repository: "synthetic", number: 6)]
        state.boardFrame = .init(x: 1, y: 2, width: 300, height: 500)
        return state
    }

    func testRoundTripAndLastEditWins() async throws {
        let url = try directory().appendingPathComponent("owned/state.json")
        let repository = StateRepository(url: url)
        let empty = try await repository.load()
        XCTAssertEqual(empty, AppState())
        try await repository.save(state("first"))
        try await repository.save(state("last edit"))
        let result = try await StateRepository(url: url).load()
        XCTAssertEqual(result, state("last edit"))
        let json = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(json.contains("2023-11-14T22:13:20Z"))
        XCTAssertFalse(json.contains("last edit"), "The index must not duplicate Markdown source")
        let sourceURL = await repository.noteFileURL(id: result.notes[0].id)
        XCTAssertEqual(try Data(contentsOf: sourceURL), Data("last edit".utf8))
    }

    func testSaveAndCloseKeepsFinalSnapshotWhenOlderQueuedWriteArrivesLater() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        let older = state("older captured edit")
        let final = state("final quit edit")
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let queuedOlderWrite = Task.detached {
            for await _ in stream {
                try await repository.save(older)
                break
            }
        }
        try await repository.saveAndClose(final)
        continuation.yield(())
        continuation.finish()
        try await queuedOlderWrite.value
        try await repository.saveAndClose(older)
        let persisted = try await StateRepository(url: url).load()
        XCTAssertEqual(persisted, final)
    }

    func testFailedSaveAndCloseRemainsOpenForEditsAndRetry() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        try await repository.save(state("before failed close"))
        var invalid = state("invalid quit snapshot")
        invalid.boardFrame = .init(x: .nan, y: 0, width: 300, height: 500)
        do {
            try await repository.saveAndClose(invalid)
            XCTFail("Expected failed close")
        } catch { XCTAssertEqual(error as? StateError, .unwritable) }
        try await repository.save(state("kept open edit"))
        let keptOpen = try await StateRepository(url: url).load()
        XCTAssertEqual(keptOpen, state("kept open edit"))
        try await repository.saveAndClose(state("successful retry"))
        try await repository.save(state("must not overwrite final"))
        let persisted = try await StateRepository(url: url).load()
        XCTAssertEqual(persisted, state("successful retry"))
    }

    func testNewStoragePermissionsAndExistingDirectoryPreserved() async throws {
        let root = try directory()
        let newURL = root.appendingPathComponent("created/state.json")
        try await StateRepository(url: newURL).save(state("private"))
        func permissions(_ url: URL) throws -> Int {
            (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue
                & 0o777
        }
        XCTAssertEqual(try permissions(newURL.deletingLastPathComponent()), 0o700)
        XCTAssertEqual(try permissions(newURL), 0o600)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try await StateRepository(url: root.appendingPathComponent("state.json")).save(state("existing parent"))
        XCTAssertEqual(try permissions(root), 0o755)
    }

    func testReplacementIsPrivateAndFailedEncodingPreservesOriginalWithoutTemporaryFiles() async throws {
        let root = try directory()
        let url = root.appendingPathComponent("state.json")
        let repository = StateRepository(url: url)
        try await repository.save(state("original"))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        try await repository.save(state("private replacement"))
        let mode = (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue
        XCTAssertEqual(mode & 0o777, 0o600)
        let original = try Data(contentsOf: url)
        var invalid = state("must not replace")
        invalid.boardFrame = .init(x: .nan, y: 0, width: 300, height: 500)
        do {
            try await repository.save(invalid)
            XCTFail("Expected nonfinite JSON encode failure")
        } catch { XCTAssertEqual(error as? StateError, .unwritable) }
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["notes", "state.json"])
    }

    func testCorruptStatePreservedAndExplicitBackupAllowsRecovery() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let corrupt = Data("{not-json".utf8)
        try corrupt.write(to: url)
        let repository = StateRepository(url: url)
        do {
            _ = try await repository.load()
            XCTFail("Expected corruption")
        } catch { XCTAssertEqual(error as? StateError, .corrupt) }
        do {
            try await repository.save(state("replacement"))
            XCTFail("Expected recovery gate")
        } catch { XCTAssertEqual(error as? StateError, .recoveryRequired) }
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
        let backup = try await repository.recoverByBackingUp()
        XCTAssertNil(backup.state)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backup.backup)), corrupt)
        try await repository.save(state("recovered"))
        let recovered = try await repository.load()
        XCTAssertEqual(recovered, state("recovered"))
    }

    func testNewerSchemaRefusesOverwriteEvenWithoutPriorLoad() async throws {
        let url = try directory().appendingPathComponent("state.json")
        let newer = Data(#"{"schemaVersion":999,"future":"data"}"#.utf8)
        try newer.write(to: url)
        let repository = StateRepository(url: url)
        do {
            try await repository.save(state("replace"))
            XCTFail("Expected unsupported schema")
        } catch { XCTAssertEqual(error as? StateError, .unsupportedVersion(999)) }
        do {
            try await repository.save(state("again"))
            XCTFail("Expected recovery gate")
        } catch { XCTAssertEqual(error as? StateError, .recoveryRequired) }
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    func testDeterministicWriteFailureUsesSanitizedError() async throws {
        let blocker = try directory().appendingPathComponent("regular-file")
        try Data("blocker".utf8).write(to: blocker)
        let repository = StateRepository(url: blocker.appendingPathComponent("state.json"))
        do {
            try await repository.save(state("cannot write"))
            XCTFail("Expected failure")
        } catch {
            XCTAssertEqual(error as? StateError, .unwritable)
            XCTAssertFalse(error.localizedDescription.contains(blocker.path))
        }
        XCTAssertEqual(try String(contentsOf: blocker, encoding: .utf8), "blocker")
    }
}

final class ReferenceIdentityTests: XCTestCase {
    func testPullRequestLinksStayOnGitHub() {
        let tricked = PullRequestReference(
            host: "github.com@evil.example", owner: "byanthny", repository: "stow", number: 12)
        XCTAssertEqual(tricked.url.absoluteString, "https://github.com/byanthny/stow/pull/12")
        let odd = PullRequestReference(host: "not a host", owner: "a?b", repository: "c#d", number: 3)
        XCTAssertEqual(odd.url.host, "github.com")
        XCTAssertEqual(odd.url.path, "/a?b/c#d/pull/3")
    }

    func testGitHubReferenceIdentityIsCaseInsensitive() {
        let pasted = PullRequestReference(owner: "Example", repository: "Desktop", number: 42)
        let fetched = PullRequestReference(owner: "example", repository: "desktop", number: 42)
        XCTAssertEqual(pasted, fetched)
        XCTAssertTrue([pasted].contains(fetched))
        XCTAssertEqual(Set([pasted, fetched]).count, 1)
    }
}
