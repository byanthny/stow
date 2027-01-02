import Foundation
import StowExtensionSDK
import XCTest

@testable import StowCore

final class OwnerTests: XCTestCase {
    private func ref(_ owner: String, _ repo: String = "repo", _ number: Int = 1) -> PullRequestReference {
        PullRequestReference(owner: owner, repository: repo, number: number)
    }

    private func card(_ owner: String, _ repo: String = "repo", _ number: Int = 1, pinned: Bool = false) -> BoardCard {
        BoardCard(
            moduleID: "org.stow.test",
            card: ModuleCard(
                id: ref(owner, repo, number).id, sectionID: "waiting", title: "\(owner) \(number)",
                facetValues: [BoardFacet.owner: owner]), isPinned: pinned)
    }

    private var unowned: BoardCard {
        BoardCard(moduleID: "org.stow.test", card: ModuleCard(id: "x", sectionID: "waiting", title: "Synthetic"))
    }

    func testSummariesCountUndismissedCardsAndKeepSelectedOwnersWithoutCards() {
        let cards = [card("acme", "a", 1), card("acme", "a", 2), card("beta", "b", 1)]
        let summaries = ownerSummaries(
            cards: cards + [unowned], dismissed: [cards[1].id], selection: OwnerSelection(["gone"]), order: .alphabetical)
        XCTAssertEqual(
            summaries,
            [
                OwnerSummary(owner: "acme", cardCount: 1, isSelected: false),
                OwnerSummary(owner: "beta", cardCount: 1, isSelected: false),
                OwnerSummary(owner: "gone", cardCount: 0, isSelected: true),
            ])
    }

    func testAnOwnerWhoseCardsAreAllDismissedStaysKnown() {
        let dismissed = card("Quiet")
        let summaries = ownerSummaries(
            cards: [dismissed], dismissed: [dismissed.id], selection: OwnerSelection(), order: .alphabetical)
        XCTAssertEqual(summaries, [OwnerSummary(owner: "Quiet", cardCount: 0, isSelected: false)])
    }

    func testOwnerMatchingIgnoresCase() {
        let acme = card("Acme")
        let selection = OwnerSelection(["acme"])
        XCTAssertTrue(isShown(acme, selection: selection))
        XCTAssertFalse(isShown(card("Other"), selection: selection))
        let summaries = ownerSummaries(
            cards: [acme, card("ACME", "x", 2)], dismissed: [], selection: selection, order: .alphabetical)
        XCTAssertEqual(summaries, [OwnerSummary(owner: "Acme", cardCount: 2, isSelected: true)])
    }

    func testPinsAndCardsWithoutAnOwnerAlwaysShow() {
        let selection = OwnerSelection(["acme"])
        XCTAssertFalse(isShown(card("other"), selection: selection))
        XCTAssertTrue(isShown(card("other", pinned: true), selection: selection))
        XCTAssertTrue(isShown(unowned, selection: selection))
        XCTAssertTrue(isShown(card("other"), selection: OwnerSelection()))
    }

    func testGroupingKeepsCardOrderAndSortsOwners() {
        let cards = [
            card("zulu", "r", 1), card("Amy", "r", 2), card("zulu", "r", 3), card("bob", "r", 4),
            card("AMY", "r", 5), card("bob", "r", 6), card("zulu", "r", 7),
        ]
        let alphabetical = groupedByFacet(cards, BoardFacet.owner, order: .alphabetical)
        XCTAssertEqual(alphabetical.map(\.name), ["Amy", "bob", "zulu"])
        XCTAssertEqual(alphabetical[0].cards.map(\.card.title), ["Amy 2", "AMY 5"])
        XCTAssertEqual(alphabetical[2].cards.map(\.card.title), ["zulu 1", "zulu 3", "zulu 7"])
        let most = groupedByFacet(cards, BoardFacet.owner, order: .mostCards)
        XCTAssertEqual(most.map(\.name), ["zulu", "Amy", "bob"])
    }

    func testAnOlderLoginStaysInTheSelection() throws {
        // An older login can end in a hyphen. Loading it must not widen the selection to every owner.
        let selection = try JSONDecoder().decode(OwnerSelection.self, from: Data(#"{"owners":["old-login-"]}"#.utf8))
        XCTAssertEqual(selection.owners, ["old-login-"])
        XCTAssertEqual(try JSONDecoder().decode(OwnerSelection.self, from: JSONEncoder().encode(selection)), selection)
    }

    func testOwnerControlVisibility() {
        let one = [card("acme", "r", 1), card("Acme", "r", 2), unowned]
        let two = one + [card("beta")]
        let all = OwnerSelection()
        XCTAssertFalse(showsOwnerControl(cards: one, selection: all, alwaysShow: false))
        XCTAssertTrue(showsOwnerControl(cards: two, selection: all, alwaysShow: false))
        XCTAssertTrue(showsOwnerControl(cards: one, selection: OwnerSelection(["x"]), alwaysShow: false))
        XCTAssertTrue(showsOwnerControl(cards: [], selection: all, alwaysShow: true))
    }

    func testLinkedNotesHideOnlyWhenEnabled() {
        let selection = OwnerSelection(["acme"])
        let linkedOut = Note(markdown: "x", pullRequest: ref("other"))
        let linkedIn = Note(markdown: "x", pullRequest: ref("ACME"))
        let standalone = Note(markdown: "x")
        XCTAssertTrue(isNoteShown(linkedOut, selection: selection, hidesLinkedNotes: false))
        XCTAssertFalse(isNoteShown(linkedOut, selection: selection, hidesLinkedNotes: true))
        XCTAssertTrue(isNoteShown(linkedIn, selection: selection, hidesLinkedNotes: true))
        XCTAssertTrue(isNoteShown(standalone, selection: selection, hidesLinkedNotes: true))
        XCTAssertTrue(isNoteShown(linkedOut, selection: OwnerSelection(), hidesLinkedNotes: true))
    }

    func testAddOwnerTakesOnlyGitHubLoginsAndSelectionHelpersKeepSpelling() {
        let invalid = ["", "-acme", "acme-", "a--b", "_ab", "a.b", "acme labs", "ácme", String(repeating: "a", count: 40)]
        for login in invalid { XCTAssertNotNil(OwnerSelection.problem(with: login), login) }
        for login in ["a", "acme-labs", "acme_labs", "Acme2", String(repeating: "a", count: 39)] {
            XCTAssertNil(OwnerSelection.problem(with: login), login)
        }
        XCTAssertEqual(OwnerSelection.problem(with: ""), "Enter the GitHub login of an organization or user.")
        XCTAssertEqual(
            OwnerSelection.problem(with: "a.b"),
            "A GitHub login uses only letters from A to Z, numbers, hyphens, and underscores.")
        XCTAssertEqual(
            OwnerSelection.problem(with: String(repeating: "a", count: 40)), "A GitHub login has at most 39 characters."
        )
        XCTAssertEqual(
            OwnerSelection.problem(with: "a--b"),
            "A GitHub login can’t start or end with a hyphen or underscore, or have two in a row.")

        XCTAssertEqual(OwnerSelection(["acme"]).adding("Beta").owners, ["acme", "Beta"])
        XCTAssertEqual(OwnerSelection(["acme"]).adding("ACME").owners, ["acme"])
        XCTAssertEqual(OwnerSelection(["acme", "beta"]).toggling("ACME").owners, ["beta"])
        XCTAssertTrue(
            OwnerSelection(["acme"]).toggling("acme").isAll, "Taking out the last owner selects All organizations")
    }
}
