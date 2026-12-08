import Foundation
import StowExtensionSDK
import XCTest

@testable import StowCore

final class ModuleCardTests: XCTestCase {
    private let reference = PullRequestReference(owner: "Octo-Org", repository: "Widgets", number: 7)

    private func snapshot(state: String = "OPEN", decision: String? = "APPROVED") -> PullRequestSnapshot {
        PullRequestSnapshot(
            reference: reference, title: "Synthetic change", isViewerAuthor: true, state: state, isDraft: false,
            mergeable: "MERGEABLE", mergeStateStatus: "CLEAN", reviewDecision: decision, checksState: "SUCCESS",
            checksKnown: true, readinessIsComplete: true, createdAt: Date(timeIntervalSince1970: 1_000),
            updatedAt: Date(timeIntervalSince1970: 2_000), observedStateSince: Date(timeIntervalSince1970: 3_000))
    }

    func testACardShowsWhatThePullRequestCardShows() {
        let pr = snapshot()
        let card = pr.moduleCard(isPinned: false)
        let status = pr.cardStatus(under: classify(pr))
        XCTAssertEqual(card.id, pr.id)
        XCTAssertEqual(card.sectionID, classify(pr).section.rawValue)
        XCTAssertEqual(card.status, StatusLine(headline: status.headline, tone: .init(status.tone), notes: status.notes))
        XCTAssertEqual(card.indicator, Indicator(label: status.checks.label, tone: status.checks.tone.map(ModuleTone.init)))
        XCTAssertEqual(
            card.eyebrow,
            [TextRun("Octo-Org"), TextRun("/Widgets", style: .accent), TextRun(" #7", style: .muted)])
        XCTAssertEqual(card.link, "https://github.com/Octo-Org/Widgets/pull/7")
        XCTAssertEqual(card.timestamp, Timestamp("Active", Date(timeIntervalSince1970: 2_000)))
        XCTAssertEqual(
            card.facts,
            [Timestamp("Opened", Date(timeIntervalSince1970: 1_000)), Timestamp("State observed", Date(timeIntervalSince1970: 3_000))])
        XCTAssertEqual(card.outline, .success)
        XCTAssertEqual(card.accentKey, "octo-org/widgets")
        XCTAssertEqual(card.facetValues, ["owner": "Octo-Org"])
        XCTAssertEqual(card.summary, "Widgets: Synthetic change")
        XCTAssertTrue(card.hasDetails)
    }

    func testMergedCardsGoToMergedUnlessPinned() {
        let merged = snapshot(state: "MERGED")
        XCTAssertEqual(merged.moduleCard(isPinned: false).sectionID, "merged")
        XCTAssertEqual(merged.moduleCard(isPinned: true).sectionID, "waiting")
        XCTAssertEqual(merged.moduleCard(isPinned: false).outline, .done)
    }

    func testAPinnedPullRequestFromSomeoneElseWatches() {
        var pr = snapshot(decision: nil)
        pr.isViewerAuthor = false
        pr.hasDirectReviewRequest = false
        XCTAssertEqual(classify(pr, isPinned: true).section, .watching)
        XCTAssertEqual(pr.moduleCard(isPinned: true).sectionID, watchingSectionID)
    }

    func testATitleThatIsOnlyTheReferenceHasNoEyebrow() {
        var pr = snapshot()
        pr.title = reference.displayName
        XCTAssertEqual(pr.moduleCard(isPinned: false).eyebrow, [])
    }

    func testStaleAndUnavailableCardsAreStaleWithoutAnApprovedOutline() {
        var stale = snapshot()
        stale.markStale()
        XCTAssertTrue(stale.moduleCard(isPinned: false).isStale)
        XCTAssertNil(stale.moduleCard(isPinned: false).outline)
        var unavailable = snapshot()
        unavailable.isUnavailable = true
        XCTAssertTrue(unavailable.moduleCard(isPinned: false).isStale)
    }
}
