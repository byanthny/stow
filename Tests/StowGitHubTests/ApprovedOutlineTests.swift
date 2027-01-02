import Foundation
import StowCore
import XCTest

@testable import StowGitHub

@MainActor
final class ApprovedOutlineTests: XCTestCase {
    private func card(decision: String? = nil, reviews: [String]? = nil) -> PullRequestSnapshot {
        var card = PullRequestSnapshot(
            reference: .init(owner: "octo-org", repository: "widgets", number: 4), title: "Synthetic",
            isViewerAuthor: true, isDraft: false, mergeable: "MERGEABLE", mergeStateStatus: "CLEAN",
            reviewDecision: decision, checksState: "SUCCESS", checksKnown: true, readinessIsComplete: true)
        card.latestReviewStates = reviews
        return card
    }

    func testApprovalWithNoDecisionOutlines() {
        XCTAssertTrue(card(reviews: ["APPROVED"]).showsApprovedOutline)
        XCTAssertTrue(card(reviews: ["APPROVED", "COMMENTED"]).showsApprovedOutline)
    }

    func testChangesRequestedOrNoApprovalDoesNotOutline() {
        XCTAssertFalse(card(reviews: ["APPROVED", "CHANGES_REQUESTED"]).showsApprovedOutline)
        XCTAssertFalse(card(reviews: ["CHANGES_REQUESTED"]).showsApprovedOutline)
        XCTAssertFalse(card(reviews: []).showsApprovedOutline)
    }

    func testUnknownReviewsNeverOutline() {
        XCTAssertFalse(card(reviews: nil).showsApprovedOutline)
    }

    func testStaleUnavailableAndTerminalDoNotOutline() {
        var stale = card(reviews: ["APPROVED"])
        stale.isStale = true
        XCTAssertFalse(stale.showsApprovedOutline)
        var unavailable = card(reviews: ["APPROVED"])
        unavailable.isUnavailable = true
        XCTAssertFalse(unavailable.showsApprovedOutline)
        for state in ["MERGED", "CLOSED", "UNKNOWN"] {
            var terminal = card(reviews: ["APPROVED"])
            terminal.state = state
            XCTAssertFalse(terminal.showsApprovedOutline, state)
        }
    }

    func testAnExistingDecisionStillDecides() {
        XCTAssertTrue(card(decision: "APPROVED").showsApprovedOutline)
        XCTAssertFalse(card(decision: "REVIEW_REQUIRED", reviews: ["APPROVED"]).showsApprovedOutline)
        XCTAssertFalse(card(decision: "CHANGES_REQUESTED", reviews: ["APPROVED"]).showsApprovedOutline)
    }

    func testAnOutlinedCardSaysApproved() {
        let approved = card(reviews: ["APPROVED"])
        XCTAssertEqual(approved.cardStatus(under: classify(approved)).notes, ["Approved"])
        var others = approved
        others.isViewerAuthor = false
        XCTAssertEqual(others.cardStatus(under: classify(others)).notes, ["Approved"])
        var stale = approved
        stale.isStale = true
        XCTAssertEqual(stale.cardStatus(under: classify(stale)).notes, [], "Unknown approval says nothing")
    }

    func testIsApprovedIsUnchangedByReviews() {
        XCTAssertFalse(card(reviews: ["APPROVED"]).isApproved)
    }

    func testWithoutADecisionTheReviewsDecideReadiness() {
        func reason(_ reviews: [String]?) -> AttentionReason { classify(card(reviews: reviews)).reason }
        XCTAssertEqual(reason([]), .readyToMerge)
        XCTAssertEqual(reason(["APPROVED"]), .readyToMerge)
        XCTAssertEqual(reason(["CHANGES_REQUESTED"]), .changesRequested)
        XCTAssertEqual(reason(["APPROVED", "CHANGES_REQUESTED"]), .changesRequested)
        XCTAssertEqual(reason(nil), .readinessUnknown, "Reviews that couldn’t be read never mean ready")
        let requested = card(reviews: ["CHANGES_REQUESTED"])
        let status = requested.cardStatus(under: classify(requested))
        XCTAssertEqual(status.headline, "Changes requested")
        XCTAssertEqual(status.notes, [])
        var others = requested
        others.isViewerAuthor = false
        XCTAssertEqual(others.cardStatus(under: classify(others)).notes, ["Changes requested"])
    }

    func testReviewsNeverChangeWhatADecisionSays() {
        for decision in ["APPROVED", "REVIEW_REQUIRED", "CHANGES_REQUESTED"] {
            for reviews in [nil, [], ["APPROVED"], ["CHANGES_REQUESTED"]] as [[String]?] {
                var with = card(decision: decision, reviews: reviews)
                var without = card(decision: decision)
                XCTAssertEqual(classify(with), classify(without))
                if !with.showsApprovedOutline || with.isApproved {
                    XCTAssertEqual(with.cardStatus(under: classify(with)), without.cardStatus(under: classify(without)))
                }
                XCTAssertEqual(with.readinessIsComplete, without.readinessIsComplete)
                with.markStale()
                without.markStale()
                XCTAssertEqual(classify(with), classify(without))
            }
        }
    }

    func testSavedDataWithoutReviewsDecodesAsUnknown() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoder.encode(card(reviews: ["APPROVED"]))) as? [String: Any])
        object.removeValue(forKey: "latestReviewStates")
        let decoded = try decoder.decode(PullRequestSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.latestReviewStates)
        XCTAssertFalse(decoded.showsApprovedOutline)
    }
}
