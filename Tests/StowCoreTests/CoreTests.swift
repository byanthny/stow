import Foundation
import XCTest

@testable import StowCore

@MainActor
final class AttentionTests: XCTestCase {
    private func ready() -> PullRequestSnapshot {
        .init(
            reference: .init(owner: "sample", repository: "project", number: 1), title: "Synthetic",
            isViewerAuthor: true, isDraft: false, mergeable: "MERGEABLE", mergeStateStatus: "CLEAN",
            reviewDecision: "APPROVED", checksState: "SUCCESS", checksKnown: true, readinessIsComplete: true)
    }

    func testOwnAttentionPriorityAndDraftTerminalOverrides() {
        var snapshot = ready()
        XCTAssertEqual(classify(snapshot), .init(section: .needsYou, reason: .readyToMerge))
        snapshot.checksState = "ERROR"
        XCTAssertEqual(classify(snapshot).reason, .checksFailing)
        snapshot.reviewDecision = "CHANGES_REQUESTED"
        XCTAssertEqual(classify(snapshot).reason, .changesRequested)
        snapshot.mergeStateStatus = "DIRTY"
        XCTAssertEqual(classify(snapshot).reason, .resolveConflicts)
        snapshot.isDraft = true
        XCTAssertEqual(classify(snapshot), .init(section: .waiting, reason: .draft))
        snapshot.state = "MERGED"
        XCTAssertEqual(classify(snapshot).reason, .merged)
        snapshot.state = "CLOSED"
        XCTAssertEqual(classify(snapshot).reason, .closed)
    }

    func testApprovedNeedsAnOpenFreshApproval() {
        XCTAssertTrue(ready().isApproved)
        var failing = ready()
        failing.checksState = "FAILURE"
        XCTAssertTrue(failing.isApproved, "Approval doesn't depend on checks")
        var stale = ready()
        stale.isStale = true
        XCTAssertFalse(stale.isApproved)
        var unavailable = ready()
        unavailable.isUnavailable = true
        XCTAssertFalse(unavailable.isApproved)
        for decision in [nil, "REVIEW_REQUIRED", "CHANGES_REQUESTED", "SYNTHETIC_FUTURE_VALUE"] {
            var unapproved = ready()
            unapproved.reviewDecision = decision
            XCTAssertFalse(unapproved.isApproved, decision ?? "none")
        }
        for state in ["MERGED", "CLOSED", "UNKNOWN"] {
            var terminal = ready()
            terminal.state = state
            XCTAssertFalse(terminal.isApproved, state)
        }
    }

    func testMergedOutlineFollowsTheLastObservedMerge() {
        var merged = ready()
        merged.state = "MERGED"
        XCTAssertTrue(merged.isMerged)
        XCTAssertTrue(merged.isTerminal)
        merged.isStale = true
        merged.isUnavailable = true
        XCTAssertTrue(merged.isMerged, "A merge can't be undone")
        var closed = ready()
        closed.state = "CLOSED"
        XCTAssertFalse(closed.isMerged)
        XCTAssertTrue(closed.isTerminal)
        for state in ["OPEN", "UNKNOWN", "merged"] {
            var other = ready()
            other.state = state
            XCTAssertFalse(other.isMerged, state)
            XCTAssertFalse(other.isTerminal, state)
        }
    }

    func testStaleSuccessWaitsButKnownFailuresAndConflictsRemainActionable() {
        var snapshot = ready()
        snapshot.isStale = true
        XCTAssertEqual(classify(snapshot).section, .waiting)
        snapshot.checksState = "FAILURE"
        XCTAssertEqual(classify(snapshot), .init(section: .needsYou, reason: .checksFailing))
        snapshot.mergeable = "CONFLICTING"
        XCTAssertEqual(classify(snapshot), .init(section: .needsYou, reason: .resolveConflicts))
    }

    func testSnapshotMarkedStaleNeverClassifiesAsReady() {
        XCTAssertEqual(classify(ready()).reason, .readyToMerge)
        let checks: [String?] = [nil, "SUCCESS", "PENDING", "EXPECTED", "FAILURE", "ERROR", "FUTURE"]
        let reviews: [String?] = [nil, "APPROVED", "REVIEW_REQUIRED", "CHANGES_REQUESTED", "FUTURE"]
        for checksState in checks {
            for reviewDecision in reviews {
                var snapshot = ready()
                snapshot.checksState = checksState
                snapshot.reviewDecision = reviewDecision
                snapshot.markStale()
                let label = "\(checksState ?? "no checks"), \(reviewDecision ?? "no review")"
                XCTAssertTrue(snapshot.isStale, label)
                XCTAssertFalse(snapshot.isApproved, label)
                for isPinned in [false, true] {
                    XCTAssertNotEqual(classify(snapshot, isPinned: isPinned).reason, .readyToMerge, label)
                }
            }
        }
    }

    func testKnownEmptyChecksAndReviewsPermitReadiness() {
        var snapshot = ready()
        snapshot.checksState = nil
        snapshot.reviewDecision = nil
        XCTAssertEqual(classify(snapshot).reason, .readyToMerge)
        snapshot.checksKnown = false
        XCTAssertEqual(classify(snapshot).section, .waiting)
        snapshot.checksKnown = true
        snapshot.readinessIsComplete = false
        XCTAssertEqual(classify(snapshot).section, .waiting)
    }

    func testUnknownAndIncompleteValuesNeverBecomeReady() {
        let mutations: [(inout PullRequestSnapshot) -> Void] = [
            { $0.state = "FUTURE" }, { $0.isDraft = nil }, { $0.mergeable = nil },
            { $0.mergeable = "UNKNOWN" }, { $0.mergeStateStatus = "FUTURE" },
            { $0.reviewDecision = "FUTURE" }, { $0.reviewDecision = "REVIEW_REQUIRED" },
            { $0.checksState = "FUTURE" }, { $0.checksKnown = false },
            { $0.readinessIsComplete = false }, { $0.isUnavailable = true },
        ]
        for mutation in mutations {
            var snapshot = ready()
            mutation(&snapshot)
            XCTAssertEqual(classify(snapshot).section, .waiting, "Unexpected readiness: \(snapshot)")
        }
    }

    func testOtherAuthorsAndUnknownOwnershipNeedDirectReview() {
        for author: Bool? in [false, nil] {
            var snapshot = ready()
            snapshot.isViewerAuthor = author
            snapshot.hasDirectReviewRequest = false
            snapshot.checksState = "FAILURE"
            snapshot.reviewDecision = "CHANGES_REQUESTED"
            XCTAssertEqual(classify(snapshot).section, .waiting)
            XCTAssertEqual(classify(snapshot, isPinned: true), .init(section: .watching, reason: .watching))
            snapshot.hasDirectReviewRequest = nil
            XCTAssertEqual(classify(snapshot).section, .waiting)
            snapshot.hasDirectReviewRequest = true
            XCTAssertEqual(classify(snapshot), .init(section: .needsYou, reason: .reviewRequested))
            XCTAssertEqual(classify(snapshot, isPinned: true).section, .needsYou, "A direct request beats watching")
        }
    }

    func testWatchingHoldsOnlyOpenPinnedPullRequestsFromOthers() {
        var others = ready()
        others.isViewerAuthor = false
        others.hasDirectReviewRequest = false
        XCTAssertEqual(classify(others, isPinned: true).section, .watching)
        XCTAssertEqual(classify(ready(), isPinned: true).section, .needsYou, "Your own pinned card isn't watched")
        for state in ["MERGED", "CLOSED"] {
            var terminal = others
            terminal.state = state
            XCTAssertEqual(classify(terminal, isPinned: true).section, .waiting, state)
        }
        var unavailable = others
        unavailable.isUnavailable = true
        XCTAssertEqual(classify(unavailable, isPinned: true), .init(section: .waiting, reason: .unavailable))
    }

    func testBehindIsInformationalAndConflictCanUseEitherField() {
        var snapshot = ready()
        snapshot.mergeStateStatus = "BEHIND"
        XCTAssertEqual(classify(snapshot), .init(section: .waiting, reason: .behindBaseBranch))
        snapshot.mergeable = "CONFLICTING"
        XCTAssertEqual(classify(snapshot).reason, .resolveConflicts)
        snapshot.mergeable = "MERGEABLE"
        snapshot.checksState = "FAILURE"
        XCTAssertEqual(classify(snapshot).reason, .checksFailing)
    }

    func testReviewAndChecksOutrankBeingBehind() {
        var snapshot = ready()
        snapshot.mergeStateStatus = "BEHIND"
        snapshot.reviewDecision = "REVIEW_REQUIRED"
        XCTAssertEqual(classify(snapshot), .init(section: .waiting, reason: .reviewRequired))
        snapshot.checksState = "PENDING"
        XCTAssertEqual(classify(snapshot), .init(section: .waiting, reason: .checksPending))
    }

    func testPullRequestLinksStayOnGitHub() {
        let tricked = PullRequestReference(
            host: "github.com@evil.example", owner: "byanthny", repository: "stow", number: 12)
        XCTAssertEqual(tricked.url.absoluteString, "https://github.com/byanthny/stow/pull/12")
        let odd = PullRequestReference(host: "not a host", owner: "a?b", repository: "c#d", number: 3)
        XCTAssertEqual(odd.url.host, "github.com")
        XCTAssertEqual(odd.url.path, "/a?b/c#d/pull/3")
    }

    func testChecksShowGitHubStyleStatus() {
        let cases: [(String?, Bool, String, AttentionTone?)] = [
            ("SUCCESS", true, "Checks passed", .success), ("FAILURE", true, "Checks failing", .failure),
            ("ERROR", true, "Checks failing", .failure), ("PENDING", true, "Checks running", .pending),
            ("EXPECTED", true, "Checks running", .pending), (nil, true, "No checks", nil),
            (nil, false, "Checks unknown", nil), ("NEUTRAL", true, "Checks unknown", nil),
        ]
        for (state, known, label, tone) in cases {
            var pullRequest = ready()
            pullRequest.checksState = state
            pullRequest.checksKnown = known
            XCTAssertEqual(pullRequest.checksStatus, ChecksStatus(label: label, tone: tone), state ?? "none")
        }
    }

    func testEveryGitHubCheckStateHasOneOutcome() {
        typealias Group = (
            states: [String], outcome: CheckOutcome, tone: AttentionTone, symbol: String, attention: Bool
        )
        let groups: [Group] = [
            (["SUCCESS"], .success, .success, "checkmark.circle", false),
            (
                ["FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"], .failure,
                .failure, "xmark.circle", true
            ),
            (
                ["PENDING", "EXPECTED", "QUEUED", "IN_PROGRESS", "WAITING", "REQUESTED"], .pending, .pending, "clock",
                true
            ),
            (["NEUTRAL", "SKIPPED"], .neutral, .neutral, "minus.circle", false),
            (["UNKNOWN", "future-state"], .unknown, .neutral, "questionmark.circle", true),
        ]
        for group in groups {
            for state in group.states {
                let outcome = CheckSummary(name: "Synthetic", state: state).outcome
                XCTAssertEqual(outcome, group.outcome, state)
                XCTAssertEqual(outcome.tone, group.tone, state)
                XCTAssertEqual(outcome.symbol, group.symbol, state)
                XCTAssertEqual(outcome.isPassing, group.outcome == .success, state)
                XCTAssertEqual(outcome.mayNeedAttention, group.attention, state)
            }
        }
    }

    func testSkippedAndNeutralChecksAreMutedNotPassed() {
        for state in ["NEUTRAL", "SKIPPED"] {
            let outcome = CheckOutcome(githubState: state)
            XCTAssertEqual(outcome.symbol, "minus.circle", state)
            XCTAssertNotEqual(outcome.symbol, CheckOutcome(githubState: "SUCCESS").symbol, state)
            XCTAssertFalse(outcome.isPassing, state)
            XCTAssertEqual(outcome.tone, .neutral, state)
        }
    }

    func testReviewDecisionsReadOnlyKnownValues() {
        let known: [(String, ReviewDecision)] = [
            ("APPROVED", .approved), ("CHANGES_REQUESTED", .changesRequested), ("REVIEW_REQUIRED", .reviewRequired),
        ]
        var snapshot = ready()
        for (value, decision) in known {
            XCTAssertEqual(ReviewDecision(githubValue: value), decision, value)
            snapshot.reviewDecision = value
            XCTAssertEqual(snapshot.review, decision, value)
        }
        snapshot.reviewDecision = nil
        XCTAssertNil(snapshot.review)

        // An unknown decision is no decision to the type, but still a pending review on the card and never ready.
        snapshot.reviewDecision = "FUTURE"
        XCTAssertNil(snapshot.review)
        XCTAssertEqual(classify(snapshot), .init(section: .waiting, reason: .readinessUnknown))
        XCTAssertEqual(snapshot.cardStatus(under: classify(snapshot)).notes, ["Review pending"])
        XCTAssertFalse(snapshot.isApproved)
    }

    func testCardsKeepChecksBelowAndNeverRepeatTheState() {
        let passed = ChecksStatus(label: "Checks passed", tone: .success)
        let failingChecks = ChecksStatus(label: "Checks failing", tone: .failure)

        // Failing checks move to the checks line, and the state line shows the review.
        var failing = ready()
        failing.checksState = "FAILURE"
        failing.reviewDecision = "APPROVED"
        XCTAssertEqual(
            failing.cardStatus(under: classify(failing)),
            CardStatus(headline: "Approved", tone: .success, notes: [], checks: failingChecks))
        failing.reviewDecision = nil
        XCTAssertNil(failing.cardStatus(under: classify(failing)).headline)

        var running = ready()
        running.checksState = "PENDING"
        running.reviewDecision = "REVIEW_REQUIRED"
        XCTAssertEqual(
            running.cardStatus(under: classify(running)),
            CardStatus(
                headline: "Review pending", tone: .pending, notes: [],
                checks: ChecksStatus(label: "Checks running", tone: .pending)))

        var changes = ready()
        changes.reviewDecision = "CHANGES_REQUESTED"
        XCTAssertEqual(
            changes.cardStatus(under: classify(changes)),
            CardStatus(headline: "Changes requested", tone: .failure, notes: [], checks: passed))

        var conflicts = ready()
        conflicts.mergeable = "CONFLICTING"
        conflicts.reviewDecision = "APPROVED"
        conflicts.mergeStateStatus = "BEHIND"
        XCTAssertEqual(
            conflicts.cardStatus(under: classify(conflicts)),
            CardStatus(
                headline: "Resolve conflicts", tone: .failure, notes: ["Approved", "Behind base"], checks: passed))

        // Someone else's pull request still shows its review.
        var others = ready()
        others.isViewerAuthor = false
        XCTAssertEqual(
            others.cardStatus(under: classify(others)),
            CardStatus(headline: "Waiting for review", tone: .pending, notes: ["Approved"], checks: passed))
        others.reviewDecision = "REVIEW_REQUIRED"
        XCTAssertEqual(others.cardStatus(under: classify(others)).notes, [])

        // A watched card shows its review as the headline, never "Watching".
        others.reviewDecision = "APPROVED"
        XCTAssertEqual(
            others.cardStatus(under: classify(others, isPinned: true)),
            CardStatus(headline: "Approved", tone: .success, notes: [], checks: passed))
        others.reviewDecision = nil
        XCTAssertEqual(
            others.cardStatus(under: classify(others, isPinned: true)),
            CardStatus(headline: nil, tone: .neutral, notes: [], checks: passed))

        var behind = ready()
        behind.mergeStateStatus = "BEHIND"
        XCTAssertFalse(
            behind.cardStatus(under: classify(behind)).notes.contains("Behind base"), "It's already the headline")
    }

    func testEveryReasonKeepsItsTextToneAndTopic() {
        let expected: [(reason: AttentionReason, text: String, tone: AttentionTone, checks: Bool, review: Bool)] = [
            (.readyToMerge, "Ready to merge", .success, false, false),
            (.checksFailing, "Checks failing", .failure, true, false),
            (.resolveConflicts, "Resolve conflicts", .failure, false, false),
            (.changesRequested, "Changes requested", .failure, false, true),
            (.closed, "Closed", .failure, false, false),
            (.reviewRequested, "Review requested", .pending, false, true),
            (.reviewRequired, "Review required", .pending, false, true),
            (.waitingForReview, "Waiting for review", .pending, false, true),
            (.checksPending, "Checks pending", .pending, true, false),
            (.behindBaseBranch, "Behind base branch", .pending, false, false),
            (.draft, "Draft", .neutral, false, false),
            (.watching, "Watching", .neutral, false, false),
            (.merged, "Merged", .neutral, false, false),
            (.unavailable, "Unavailable", .neutral, false, false),
            (.readinessUnknown, "Readiness unknown", .neutral, false, false),
        ]
        XCTAssertEqual(expected.map(\.reason), AttentionReason.allCases)
        for reason in AttentionReason.allCases {
            guard let row = expected.first(where: { $0.reason == reason }) else { continue }
            XCTAssertEqual(reason.rawValue, row.text)
            XCTAssertEqual(reason.tone, row.tone, row.text)
            XCTAssertEqual(reason.isAboutChecks, row.checks, row.text)
            XCTAssertEqual(reason.isAboutReview, row.review, row.text)
            XCTAssertEqual(AttentionClassification(section: .waiting, reason: reason).tone, row.tone, row.text)
        }
        XCTAssertEqual(classify(ready()).tone, .success)
        var draft = ready()
        draft.isDraft = true
        XCTAssertEqual(classify(draft).tone, .neutral)
    }
}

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
        XCTAssertNotNil(backup)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backup)), corrupt)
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

@MainActor
final class ReconciliationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private func snapshot(_ state: String = "OPEN") -> PullRequestSnapshot {
        .init(
            reference: .init(owner: "sample", repository: "synthetic", number: 1), title: "Last good title",
            isViewerAuthor: true, state: state, isDraft: false, fetchedAt: now,
            observedStateSince: now.addingTimeInterval(-500))
    }

    func testTerminalCardsLeaveWhenTheirKeepTimeEnds() {
        let seenAt = now.addingTimeInterval(120)
        for keepTime in TerminalCardKeepTime.allCases {
            for state in ["MERGED", "CLOSED"] {
                let label = "\(state) kept \(keepTime)"
                let open = reconcileSnapshots(previous: [], incoming: [snapshot()], pins: [], now: now)
                let seen = reconcileSnapshots(
                    previous: open, incoming: [snapshot(state)], pins: [], now: seenAt, keepTime: keepTime)
                guard keepTime != .dontKeep else {
                    XCTAssertTrue(seen.isEmpty, label)
                    continue
                }
                XCTAssertEqual(seen.map(\.state), [state], label)
                XCTAssertEqual(seen.first?.terminalObservedAt, seenAt, label)
                XCTAssertEqual(seen.first?.observedStateSince, seenAt, label)
                let justBefore = seenAt.addingTimeInterval(keepTime.interval - 1)
                let kept = reconcileSnapshots(
                    previous: seen, incoming: [snapshot(state)], pins: [], now: justBefore, keepTime: keepTime)
                XCTAssertEqual(kept.first?.terminalObservedAt, seenAt, label)
                let ended = seenAt.addingTimeInterval(keepTime.interval)
                XCTAssertTrue(
                    reconcileSnapshots(
                        previous: kept, incoming: [snapshot(state)], pins: [], now: ended, keepTime: keepTime
                    ).isEmpty, label)
            }
        }
        XCTAssertEqual(TerminalCardKeepTime.default, .day)
        XCTAssertEqual(TerminalCardKeepTime.hour.interval, 3_600)
        XCTAssertEqual(TerminalCardKeepTime.day.interval, 86_400)
        XCTAssertEqual(TerminalCardKeepTime.week.interval, 604_800)
    }

    func testPreservedStaleTerminalCardKeepsItsStateAndExpiresOnTime() {
        var seen = snapshot("MERGED")
        seen.terminalObservedAt = now
        var unavailable = snapshot()
        unavailable.isUnavailable = true
        for incoming in [[], [unavailable]] {
            let kept = reconcileSnapshots(
                previous: [seen], incoming: incoming, pins: [], now: now.addingTimeInterval(3_599), keepTime: .hour)
            XCTAssertEqual(kept.map(\.state), ["MERGED"])
            XCTAssertEqual(kept.first?.isStale, true)
            XCTAssertEqual(kept.first?.terminalObservedAt, now)
            XCTAssertTrue(
                reconcileSnapshots(
                    previous: [seen], incoming: incoming, pins: [], now: now.addingTimeInterval(3_600), keepTime: .hour
                ).isEmpty)
        }
        // An open card a refresh misses stays open and stale; it is never taken for merged.
        let open = reconcileSnapshots(previous: [snapshot()], incoming: [], pins: [], now: now, keepTime: .dontKeep)
        XCTAssertEqual(open.map(\.state), ["OPEN"])
        XCTAssertNil(open.first?.terminalObservedAt)
    }

    func testOneRefreshResultAppliedTwiceNeitherMovesNorDropsACard() {
        let open = reconcileSnapshots(previous: [], incoming: [snapshot()], pins: [], now: now)
        let seenAt = now.addingTimeInterval(120)
        for keepTime in TerminalCardKeepTime.allCases {
            let first = reconcileSnapshots(
                previous: open, incoming: [snapshot("MERGED")], pins: [], now: seenAt, keepTime: keepTime)
            let again = reconcileSnapshots(
                previous: first, incoming: [snapshot("MERGED")], pins: [], now: seenAt, keepTime: keepTime)
            XCTAssertEqual(again, first, "\(keepTime)")
            XCTAssertEqual(again.isEmpty, keepTime == .dontKeep, "\(keepTime)")
        }
    }

    func testPinnedTerminalCardNeverExpiresUntilUnpinned() {
        let pins = [snapshot().reference]
        for keepTime in TerminalCardKeepTime.allCases {
            var cards = reconcileSnapshots(
                previous: [], incoming: [snapshot("MERGED")], pins: pins, now: now, keepTime: keepTime)
            for later in [3_600.0, 86_400, 604_800, 6_048_000] {
                cards = reconcileSnapshots(
                    previous: cards, incoming: [snapshot("MERGED")], pins: pins, now: now.addingTimeInterval(later),
                    keepTime: keepTime)
                XCTAssertEqual(cards.count, 1, "\(keepTime)")
                XCTAssertEqual(cards.first?.terminalObservedAt, now, "\(keepTime)")
            }
            XCTAssertTrue(
                reconcileSnapshots(
                    previous: cards, incoming: [snapshot("MERGED")], pins: [], now: now.addingTimeInterval(6_048_000),
                    keepTime: keepTime
                ).isEmpty, "\(keepTime)")
        }
    }

    func testDroppingExpiredTerminalCardsKeepsOpenPinnedAndUnobservedCards() {
        var merged = snapshot("MERGED")
        merged.terminalObservedAt = now
        var pinned = merged
        pinned.reference = .init(owner: "sample", repository: "synthetic", number: 2)
        var unobserved = snapshot("CLOSED")
        unobserved.reference = .init(owner: "sample", repository: "synthetic", number: 3)
        var open = snapshot()
        open.reference = .init(owner: "sample", repository: "synthetic", number: 4)
        let cards = [merged, pinned, unobserved, open]
        let later = now.addingTimeInterval(3_600)
        XCTAssertEqual(
            droppingExpiredTerminalCards(cards, pins: [pinned.reference], keepTime: .day, now: later).map(\.id),
            cards.map(\.id))
        XCTAssertEqual(
            droppingExpiredTerminalCards(cards, pins: [pinned.reference], keepTime: .hour, now: later).map(\.id),
            [pinned.id, unobserved.id, open.id])
    }

    func testPinnedTerminalRetainedAndReopenedClearsTerminalDate() {
        var old = snapshot("CLOSED")
        old.terminalObservedAt = now.addingTimeInterval(-200_000)
        let retained = reconcileSnapshots(previous: [old], incoming: [], pins: [old.reference], now: now)
        XCTAssertEqual(retained.count, 1)
        XCTAssertEqual(retained.first?.terminalObservedAt, old.terminalObservedAt)
        let reopened = reconcileSnapshots(previous: [old], incoming: [snapshot()], pins: [], now: now)
        XCTAssertNil(reopened.first?.terminalObservedAt)
        XCTAssertEqual(reopened.first?.observedStateSince, now)
    }

    func testMissingAndUnavailablePreserveLastGoodContent() {
        var old = snapshot()
        old.details = .init(latestComment: "Synthetic comment", fetchedAt: now)
        let missing = reconcileSnapshots(previous: [old], incoming: [], pins: [], now: now)
        XCTAssertEqual(missing.first?.title, old.title)
        XCTAssertEqual(missing.first?.details, old.details)
        XCTAssertEqual(missing.first?.isStale, true)
        XCTAssertEqual(missing.first?.observedStateSince, old.observedStateSince)
        var unavailable = snapshot()
        unavailable.title = "Unavailable placeholder"
        unavailable.isUnavailable = true
        unavailable.fetchedAt = now.addingTimeInterval(60)
        let result = reconcileSnapshots(
            previous: [old], incoming: [unavailable], pins: [], now: now.addingTimeInterval(60))
        XCTAssertEqual(result.first?.title, old.title)
        XCTAssertEqual(result.first?.details, old.details)
        XCTAssertEqual(result.first?.isUnavailable, true)
        XCTAssertEqual(result.first?.isStale, true)
        XCTAssertEqual(result.first?.observedStateSince, now.addingTimeInterval(60))
    }

    func testOnlyMeaningfulClassificationChangesResetObservedAge() {
        let old = snapshot()
        var renamed = old
        renamed.title = "New synthetic title"
        renamed.updatedAt = now
        renamed.fetchedAt = now
        var result = reconcileSnapshots(previous: [old], incoming: [renamed], pins: [], now: now)
        XCTAssertEqual(result.first?.observedStateSince, old.observedStateSince)
        renamed.checksState = "FAILURE"
        result = reconcileSnapshots(previous: [old], incoming: [renamed], pins: [], now: now)
        XCTAssertEqual(result.first?.observedStateSince, now)
        var secondFailure = renamed
        secondFailure.title = "Still failed"
        result = reconcileSnapshots(
            previous: result, incoming: [secondFailure], pins: [], now: now.addingTimeInterval(100))
        XCTAssertEqual(result.first?.observedStateSince, now)
    }

    func testProviderTerminalTimestampCannotInventObservationAndDuplicateIDsAreSafe() {
        var incoming = snapshot("CLOSED")
        incoming.terminalObservedAt = now.addingTimeInterval(-500_000)
        for (previous, pins) in [([snapshot()], []), ([], [incoming.reference])] {
            let result = reconcileSnapshots(previous: previous, incoming: [incoming, incoming], pins: pins, now: now)
            XCTAssertEqual(result.count, 1)
            XCTAssertEqual(result.first?.terminalObservedAt, now)
        }
    }

    func testAnExpiredCardNeverComesBackFromTheSameResult() {
        let open = reconcileSnapshots(previous: [], incoming: [snapshot()], pins: [], now: now)
        let seen = reconcileSnapshots(previous: open, incoming: [snapshot("MERGED")], pins: [], now: now)
        XCTAssertEqual(seen.first?.terminalObservedAt, now)
        // A result that lands as the day ends, applied twice by two callers that joined one refresh.
        let dayEnds = now.addingTimeInterval(TerminalCardKeepTime.day.interval)
        let first = reconcileSnapshots(previous: seen, incoming: [snapshot("MERGED")], pins: [], now: dayEnds)
        XCTAssertTrue(first.isEmpty)
        let again = reconcileSnapshots(previous: first, incoming: [snapshot("MERGED")], pins: [], now: dayEnds)
        XCTAssertTrue(again.isEmpty)
        // A merged card no list holds, and nothing on the board knew, never shows.
        XCTAssertTrue(reconcileSnapshots(previous: [], incoming: [snapshot("CLOSED")], pins: [], now: now).isEmpty)
    }

    func testAShorterKeepTimeChosenDuringARefreshHolds() {
        let open = reconcileSnapshots(previous: [], incoming: [snapshot()], pins: [], now: now)
        let seen = reconcileSnapshots(previous: open, incoming: [snapshot("MERGED")], pins: [], now: now)
        // A refresh starts with the card on the board; while it runs, the keep time drops to an hour.
        let inFlight = [snapshot("MERGED")]
        let later = now.addingTimeInterval(2 * 3_600)
        let pruned = droppingExpiredTerminalCards(seen, pins: [], keepTime: .hour, now: later)
        XCTAssertTrue(pruned.isEmpty)
        let landed = reconcileSnapshots(previous: pruned, incoming: inFlight, pins: [], now: later, keepTime: .hour)
        XCTAssertTrue(landed.isEmpty, "Choosing a longer time again brings nothing back")
        XCTAssertTrue(
            reconcileSnapshots(previous: pruned, incoming: inFlight, pins: [], now: later, keepTime: .week).isEmpty)
    }
}

final class ReferenceIdentityTests: XCTestCase {
    func testGitHubReferenceIdentityIsCaseInsensitive() {
        let pasted = PullRequestReference(owner: "Example", repository: "Desktop", number: 42)
        let fetched = PullRequestReference(owner: "example", repository: "desktop", number: 42)
        XCTAssertEqual(pasted, fetched)
        XCTAssertTrue([pasted].contains(fetched))
        XCTAssertEqual(Set([pasted, fetched]).count, 1)
    }
}
