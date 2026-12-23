import Foundation
import StowCore
import XCTest

@testable import StowGitHub

final class ReviewActivityTests: XCTestCase {
    private let seen = Date(timeIntervalSince1970: 1_700_000_000)

    private func card(_ threads: [ReviewThreadSummary]?, stale: Bool = false, unavailable: Bool = false)
        -> PullRequestSnapshot
    {
        var card = PullRequestSnapshot(
            reference: .init(owner: "example", repository: "desktop", number: 7), title: "Synthetic card",
            readinessIsComplete: !stale, fetchedAt: seen, observedStateSince: seen)
        card.reviewActivity = threads.map(ReviewActivity.init(threads:))
        card.isStale = stale
        card.isUnavailable = unavailable
        return card
    }

    private func thread(resolved: Bool, by author: String?, minutes: Double) -> ReviewThreadSummary {
        .init(isResolved: resolved, lastCommentAuthor: author, lastCommentAt: seen.addingTimeInterval(minutes * 60))
    }

    func testBadgeCountsUnresolvedConversationsAndOtherPeoplesNewComments() {
        let threads = [
            thread(resolved: false, by: "reviewer", minutes: 5),
            thread(resolved: false, by: "Synthetic-Viewer", minutes: 6),
            thread(resolved: true, by: "reviewer", minutes: -5),
        ]
        let badge = card(threads).reviewBadge(viewer: "synthetic-viewer")?.summary(seenAt: seen)
        XCTAssertEqual(badge?.count, 2)
        XCTAssertEqual(badge?.newCount, 1)
        XCTAssertEqual(badge?.accessibilityLabel, "2 unresolved conversations, 1 new comment")
    }

    func testLabelsUseTheSingularAndLeaveOutZeroCounts() {
        let one = card([thread(resolved: false, by: "reviewer", minutes: -1)])
        XCTAssertEqual(
            one.reviewBadge(viewer: "viewer")?.summary(seenAt: seen)?.accessibilityLabel, "1 unresolved conversation")
        let two = card([thread(resolved: true, by: "a", minutes: 1), thread(resolved: true, by: nil, minutes: 2)])
        let badge = two.reviewBadge(viewer: "viewer")?.summary(seenAt: seen)
        XCTAssertEqual(badge?.count, 0)
        XCTAssertEqual(badge?.accessibilityLabel, "2 new comments", "A deleted account's comment is someone else's")
    }

    func testNoBadgeWithNothingToShowOrWithoutFreshKnownActivity() {
        let open = [thread(resolved: false, by: "reviewer", minutes: 1)]
        XCTAssertNil(
            card([]).reviewBadge(viewer: "viewer")?.summary(seenAt: seen), "Nothing to show is no badge, never 0")
        XCTAssertNil(
            card([thread(resolved: true, by: "reviewer", minutes: -1)]).reviewBadge(viewer: "v")?.summary(seenAt: seen))
        XCTAssertNil(card(nil).reviewBadge(viewer: "viewer")?.summary(seenAt: seen), "Unknown activity shows nothing")
        XCTAssertNil(card(open, stale: true).reviewBadge(viewer: "viewer")?.summary(seenAt: seen))
        XCTAssertNil(card(open, unavailable: true).reviewBadge(viewer: "viewer")?.summary(seenAt: seen))
    }

    func testNothingIsNewOnACardNeverSeen() {
        let threads = [thread(resolved: false, by: "reviewer", minutes: 1)]
        XCTAssertEqual(card(threads).reviewBadge(viewer: "viewer")?.summary(seenAt: nil)?.newCount, 0)
        XCTAssertNil(
            card([thread(resolved: true, by: "reviewer", minutes: 1)]).reviewBadge(viewer: "v")?.summary(seenAt: nil))
    }

    func testRefreshKeepsTheLastGoodActivityOnlyForACardItCouldNotRead() {
        let old = card([thread(resolved: false, by: "reviewer", minutes: 1)])
        let failed = card(nil, stale: true)
        let kept = reconcileSnapshots(previous: [old], incoming: [failed], pins: [], now: seen)
        XCTAssertEqual(kept.first?.reviewActivity, old.reviewActivity)
        XCTAssertNil(kept.first?.reviewBadge(viewer: "viewer")?.summary(seenAt: seen), "Kept, but stale, so not shown")
        let cleared = reconcileSnapshots(previous: [old], incoming: [card(nil)], pins: [], now: seen)
        XCTAssertNil(cleared.first?.reviewActivity, "A card read without its activity, such as one with 11 threads")
    }

    func testStateFrom04HasNoReviewDataAndOnlySavesItOnceUsed() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var state = AppState()
        state.pullRequests = [card(nil)]
        var written = state
        written.schemaVersion = 1
        let older = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(written)) as? [String: Any])
        XCTAssertNil(older["reviewSeenAt"], "Nothing is written until a card is seen")
        let card = try XCTUnwrap((older["pullRequests"] as? [[String: Any]])?.first)
        XCTAssertNil(card["reviewActivity"])
        let decoded = try decoder.decode(AppState.self, from: JSONSerialization.data(withJSONObject: older))
        XCTAssertEqual(decoded.reviewSeenAt, [:])
        XCTAssertEqual(decoded, state)

        state.reviewSeenAt = ["github.com/example/desktop/7": seen]
        state.pullRequests[0].reviewActivity = ReviewActivity(threads: [thread(resolved: false, by: "a", minutes: 1)])
        let roundTripped = try decoder.decode(AppState.self, from: encoder.encode(state))
        XCTAssertEqual(roundTripped, state)

        var unreadable = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(state)) as? [String: Any])
        unreadable["reviewSeenAt"] = "not a map"
        let lenient = try decoder.decode(AppState.self, from: JSONSerialization.data(withJSONObject: unreadable))
        XCTAssertEqual(lenient.reviewSeenAt, [:], "Unreadable seen dates are dropped instead of rejecting the state")
        XCTAssertEqual(lenient.pullRequests, state.pullRequests)
    }
}
