import Foundation
import StowCore
import StowExtensionSDK
import StowExtensions
import XCTest

@testable import StowGitHub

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
        XCTAssertEqual(card.status, StatusLine(headline: status.headline, tone: status.tone, notes: status.notes))
        XCTAssertEqual(card.indicator, Indicator(label: status.checks.label, tone: status.checks.tone))
        XCTAssertEqual(
            card.eyebrow,
            [TextRun("Octo-Org"), TextRun("/Widgets", style: .accent), TextRun(" #7", style: .muted)])
        XCTAssertEqual(card.link, "https://github.com/Octo-Org/Widgets/pull/7")
        XCTAssertEqual(card.timestamp, Timestamp("Active", Date(timeIntervalSince1970: 2_000)))
        XCTAssertEqual(
            card.facts,
            [
                Timestamp("Opened", Date(timeIntervalSince1970: 1_000)),
                Timestamp("State observed", Date(timeIntervalSince1970: 3_000)),
            ])
        XCTAssertEqual(card.outline, .success)
        XCTAssertEqual(card.accentKey, "octo-org/widgets")
        XCTAssertEqual(card.facetValues, ["owner": "Octo-Org", "repository": "Octo-Org/Widgets"])
        XCTAssertEqual(card.summary, "Widgets: Synthetic change")
        XCTAssertTrue(card.hasDetails)
        XCTAssertNil(card.details, "None are fetched yet")
        XCTAssertNil(card.badge, "Unknown review activity has no badge")
        XCTAssertEqual(PullRequestReference(pin: ModulePin(itemID: card.id, data: card.pinData)), reference)
    }

    func testDetailsBecomeBlocks() {
        var pr = snapshot()
        let date = Date(timeIntervalSince1970: 9)
        pr.details = PullRequestDetails(
            checks: [
                CheckSummary(name: "build", state: "IN_PROGRESS", url: URL(string: "https://example.com/build")),
                CheckSummary(name: "lint", state: "SUCCESS", url: URL(string: "file:///etc/hosts")),
            ],
            reviews: [ReviewSummary(author: "synthetic", state: "CHANGES_REQUESTED")], unresolvedThreadCount: 1,
            latestComment: "Synthetic words", latestCommentAuthor: "reviewer", latestCommentAt: date,
            commits: [CommitSummary(headline: "Synthetic commit", committedAt: date)], fetchedAt: date,
            isComplete: false)
        XCTAssertEqual(
            pr.moduleCard(isPinned: false).details,
            ModuleDetails(
                blocks: [
                    DetailBlock(rows: [
                        DetailRow(
                            label: "build", value: "in progress", url: "https://example.com/build", mark: .pending),
                        DetailRow(label: "lint", value: "success", mark: .success),
                    ]),
                    DetailBlock(rows: [DetailRow(label: "synthetic: changes requested")]),
                    DetailBlock(rows: [DetailRow(label: "1 unresolved thread")]),
                    DetailBlock(quote: DetailQuote("Synthetic words", author: "reviewer", date: date)),
                    DetailBlock(title: "Recent commits", rows: [DetailRow(label: "Synthetic commit", date: date)]),
                ], isComplete: false, fetchedAt: date))
    }

    func testTextOfAnyLengthStaysWithinTheHostsLimits() {
        var pr = snapshot()
        pr.title = String(repeating: "合", count: 900)
        let long = String(repeating: "👩‍👩‍👧‍👦", count: 900)
        pr.details = PullRequestDetails(
            checks: [CheckSummary(name: long, state: long)], reviews: [ReviewSummary(author: long, state: long)],
            latestComment: long, commits: [CommitSummary(headline: long)])
        let card = pr.moduleCard(isPinned: false)
        XCTAssertTrue(pr.title.hasPrefix(card.title))
        XCTAssertGreaterThan(card.title.count, 300, "A title in any script keeps what a card has room for")
        XCTAssertNil(ModuleHost.problem(with: ModuleBoard(cards: [card]), manifest: GitHubModule().manifest))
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
