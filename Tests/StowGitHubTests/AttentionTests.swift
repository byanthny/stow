import Foundation
import StowCore
import StowExtensionSDK
import XCTest

@testable import StowGitHub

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
        snapshot.latestReviewStates = []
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

    func testChecksShowGitHubStyleStatus() {
        let cases: [(String?, Bool, String, ModuleTone?)] = [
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
        typealias Group = (states: [String], outcome: CheckOutcome, mark: DetailMark, attention: Bool)
        let groups: [Group] = [
            (["SUCCESS"], .success, .success, false),
            (
                ["FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"], .failure,
                .failure, true
            ),
            (["PENDING", "EXPECTED", "QUEUED", "IN_PROGRESS", "WAITING", "REQUESTED"], .pending, .pending, true),
            (["NEUTRAL", "SKIPPED"], .neutral, .neutral, false),
            (["UNKNOWN", "future-state"], .unknown, .unknown, true),
        ]
        for group in groups {
            for state in group.states {
                let outcome = CheckSummary(name: "Synthetic", state: state).outcome
                XCTAssertEqual(outcome, group.outcome, state)
                XCTAssertEqual(outcome.mark, group.mark, state)
                XCTAssertEqual(outcome.isPassing, group.outcome == .success, state)
                XCTAssertEqual(outcome.mayNeedAttention, group.attention, state)
            }
        }
    }

    func testSkippedAndNeutralChecksAreMutedNotPassed() {
        for state in ["NEUTRAL", "SKIPPED"] {
            let outcome = CheckOutcome(githubState: state)
            XCTAssertEqual(outcome.mark, .neutral, state)
            XCTAssertFalse(outcome.isPassing, state)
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
        let expected: [(reason: AttentionReason, text: String, tone: ModuleTone, checks: Bool, review: Bool)] = [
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
