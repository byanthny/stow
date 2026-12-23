import Foundation
import StowCore
import XCTest

@testable import StowGitHub

@MainActor
final class ReviewedPullRequestTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    /// Someone else's open pull request, freshly read, that the reviewed search returned.
    private func reviewed(_ number: Int = 1, review: Double? = -600, commit: Double? = -60) -> PullRequestSnapshot {
        var card = PullRequestSnapshot(
            reference: .init(owner: "octo-org", repository: "widgets", number: number), title: "Synthetic widget",
            authorLogin: "octocat", isViewerAuthor: false, isDraft: false, mergeable: "MERGEABLE",
            mergeStateStatus: "CLEAN", reviewDecision: "REVIEW_REQUIRED", checksState: "SUCCESS", checksKnown: true,
            hasDirectReviewRequest: false, readinessIsComplete: true, fetchedAt: now,
            observedStateSince: now.addingTimeInterval(-500))
        card.isReviewedByViewer = true
        card.viewerLatestReviewAt = review.map(now.addingTimeInterval)
        card.newestCommitAt = commit.map(now.addingTimeInterval)
        return card
    }

    private func encode(_ state: AppState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(state)
    }

    private func decode(_ object: [String: Any]) throws -> AppState {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AppState.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func object(_ state: AppState) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: encode(state)) as? [String: Any])
    }

    func testAReviewedCardIsWatchingAndADirectRequestStillWins() {
        var card = reviewed()
        XCTAssertEqual(classify(card), .init(section: .watching, reason: .watching))
        XCTAssertEqual(classify(card, isPinned: true), .init(section: .watching, reason: .watching))
        card.hasDirectReviewRequest = true
        XCTAssertEqual(classify(card), .init(section: .needsYou, reason: .reviewRequested))
        card.hasDirectReviewRequest = false
        card.isReviewedByViewer = nil
        XCTAssertEqual(classify(card), .init(section: .waiting, reason: .waitingForReview))
    }

    func testTheReviewedSearchNeverChangesReadiness() {
        var ready = PullRequestSnapshot(
            reference: .init(owner: "octo-org", repository: "widgets", number: 2), title: "Synthetic widget",
            isViewerAuthor: true, isDraft: false, mergeable: "MERGEABLE", mergeStateStatus: "CLEAN",
            reviewDecision: "APPROVED", checksState: "SUCCESS", checksKnown: true, readinessIsComplete: true)
        var stale = ready
        stale.markStale()
        var incomplete = ready
        incomplete.readinessIsComplete = false
        for var card in [ready, stale, incomplete, reviewed()] {
            card.isReviewedByViewer = nil
            card.viewerLatestReviewAt = nil
            card.newestCommitAt = nil
            let plain = card
            card.isReviewedByViewer = true
            card.viewerLatestReviewAt = now
            card.newestCommitAt = now.addingTimeInterval(60)
            XCTAssertEqual(card.readinessIsComplete, plain.readinessIsComplete)
            XCTAssertEqual(card.isStale, plain.isStale)
            XCTAssertEqual(card.isApproved, plain.isApproved)
            if plain.isViewerAuthor == true {
                XCTAssertEqual(classify(card), classify(plain))
            } else {
                XCTAssertEqual(classify(card).section, .watching)
            }
        }
        ready.isReviewedByViewer = true
        XCTAssertEqual(classify(ready).reason, .readyToMerge)
    }

    func testTheReviewedSearchNeverResetsWhenTheStateWasObserved() {
        var before = reviewed()
        before.isReviewedByViewer = nil
        let after = reviewed()
        for (old, fresh) in [(before, after), (after, before)] {
            let result = reconcileSnapshots(previous: [old], incoming: [fresh], pins: [], now: now)
            XCTAssertEqual(result.first?.observedStateSince, old.observedStateSince)
            XCTAssertEqual(result.first?.isReviewedByViewer, fresh.isReviewedByViewer)
        }
        var requested = after
        requested.hasDirectReviewRequest = true
        let result = reconcileSnapshots(previous: [before], incoming: [requested], pins: [], now: now)
        XCTAssertEqual(result.first?.observedStateSince, now, "A real change still counts")
    }

    func testUpdatedSinceYourReviewNeedsBothDatesOnFreshOpenData() {
        XCTAssertTrue(reviewed(review: -600, commit: -60).isUpdatedSinceViewerReview)
        XCTAssertFalse(reviewed(review: -60, commit: -600).isUpdatedSinceViewerReview)
        XCTAssertFalse(reviewed(review: -60, commit: -60).isUpdatedSinceViewerReview, "Same time is not later")
        XCTAssertFalse(reviewed(review: nil, commit: -60).isUpdatedSinceViewerReview)
        XCTAssertFalse(reviewed(review: -600, commit: nil).isUpdatedSinceViewerReview)
        XCTAssertFalse(reviewed(review: nil, commit: nil).isUpdatedSinceViewerReview)
        var stale = reviewed()
        stale.markStale()
        XCTAssertFalse(stale.isUpdatedSinceViewerReview)
        var unavailable = reviewed()
        unavailable.isUnavailable = true
        XCTAssertFalse(unavailable.isUpdatedSinceViewerReview)
        for state in ["MERGED", "CLOSED", "FUTURE_STATE"] {
            var card = reviewed()
            card.state = state
            XCTAssertFalse(card.isUpdatedSinceViewerReview, state)
        }
    }

    func testTheCardSaysUpdatedSinceYourReviewOnlyWhenItIs() {
        let updated = reviewed()
        XCTAssertEqual(
            updated.cardStatus(under: classify(updated)),
            CardStatus(
                headline: "Review pending", tone: .pending, notes: ["Updated since your review"],
                checks: ChecksStatus(label: "Checks passed", tone: .success)))
        var stale = updated
        stale.markStale()
        XCTAssertEqual(stale.cardStatus(under: classify(stale)).notes, [])
        let unknown = reviewed(review: nil)
        XCTAssertEqual(unknown.cardStatus(under: classify(unknown)).notes, [])
        let older = reviewed(review: -60, commit: -600)
        XCTAssertEqual(older.cardStatus(under: classify(older)).notes, [])
    }

    func testOlderStateDecodesWithTheSettingOffAndOffIsNeverWritten() throws {
        let saved = try object(AppState())
        XCTAssertNil(saved["keepsReviewedPullRequests"], "Off writes nothing, as older versions write")
        XCTAssertFalse(try decode(saved).keepsReviewedPullRequests)
        var on = AppState()
        on.keepsReviewedPullRequests = true
        var written = try object(on)
        XCTAssertEqual(written["keepsReviewedPullRequests"] as? Bool, true)
        XCTAssertTrue(try decode(written).keepsReviewedPullRequests)
        XCTAssertEqual(try decode(written), on)
        for unreadable: Any in ["yes", NSNull(), ["true"], ["on": true]] {
            written["keepsReviewedPullRequests"] = unreadable
            XCTAssertFalse(try decode(written).keepsReviewedPullRequests, "\(unreadable)")
        }
        on.keepsReviewedPullRequests = false
        XCTAssertEqual(on, AppState())
    }

    func testOlderCardsDecodeWithNothingFromTheReviewedSearch() throws {
        var state = AppState()
        state.pullRequests = [reviewed()]
        state.schemaVersion = 1
        var saved = try object(state)
        var cards = try XCTUnwrap(saved["pullRequests"] as? [[String: Any]])
        XCTAssertEqual(cards[0]["isReviewedByViewer"] as? Bool, true)
        for key in ["isReviewedByViewer", "viewerLatestReviewAt", "newestCommitAt"] {
            cards[0].removeValue(forKey: key)
        }
        saved["pullRequests"] = cards
        let card = try XCTUnwrap(try decode(saved).pullRequests.first)
        XCTAssertNil(card.isReviewedByViewer)
        XCTAssertNil(card.viewerLatestReviewAt)
        XCTAssertNil(card.newestCommitAt)
        XCTAssertEqual(classify(card).reason, .waitingForReview)
    }

    func testTheSettingStaysOnThisMacLikeTheOtherGitHubSettings() throws {
        var state = AppState()
        state.keepsReviewedPullRequests = true
        let backup = try StowBackup.encode(state, createdAt: now)
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: backup) as? [String: Any])
        XCTAssertNil((envelope["state"] as? [String: Any])?["keepsReviewedPullRequests"])
        let restored = try StowBackup.decode(backup)
        XCTAssertFalse(restored.keepsReviewedPullRequests)
        var local = AppState()
        local.keepsReviewedPullRequests = true
        XCTAssertTrue(restored.keepingMachineLocalSettings(from: local).keepsReviewedPullRequests)
        XCTAssertFalse(state.keepingMachineLocalSettings(from: AppState()).keepsReviewedPullRequests)
        let arrived = state.preparedForArrival()
        XCTAssertFalse(arrived.keepsReviewedPullRequests)
        XCTAssertFalse(arrived.githubEnabled)
    }

    func testTurningTheSettingOffDropsReviewedOnlyCardsOnTheNextRefresh() {
        let reviewedOnly = reviewed(1)
        let pinned = reviewed(2)
        var requested = reviewed(3)
        requested.hasDirectReviewRequest = true
        var waiting = reviewed(4)
        waiting.isReviewedByViewer = nil
        let cards = [reviewedOnly, pinned, requested, waiting]
        let pins = [pinned.reference]
        XCTAssertEqual(droppingReviewedOnlyCards(cards, pins: pins).map(\.id), [pinned.id, requested.id, waiting.id])

        // With the setting on, the search brings the card back each refresh.
        let kept = reconcileSnapshots(previous: cards, incoming: cards, pins: pins, now: now)
        XCTAssertEqual(kept.map(\.id), cards.map(\.id))

        // Turned off, the next refresh starts without it, so neither a by-ID read nor a missing result keeps it.
        func fresh(_ card: PullRequestSnapshot) -> PullRequestSnapshot {
            var card = card
            card.isReviewedByViewer = nil
            card.viewerLatestReviewAt = nil
            card.newestCommitAt = nil
            return card
        }
        let previous = droppingReviewedOnlyCards(kept, pins: pins)
        let incoming = previous.map(fresh)
        let next = reconcileSnapshots(previous: previous, incoming: incoming, pins: pins, now: now)
        XCTAssertEqual(next.map(\.id), [pinned.id, requested.id, waiting.id])
        XCTAssertEqual(classify(next[0], isPinned: true).reason, .watching)
        XCTAssertEqual(classify(next[1]).reason, .reviewRequested)
        let incomplete = reconcileSnapshots(previous: previous, incoming: [], pins: pins, now: now)
        XCTAssertFalse(incomplete.contains { $0.id == reviewedOnly.id })
    }
}
