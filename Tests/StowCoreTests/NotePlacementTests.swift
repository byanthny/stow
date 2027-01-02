import Foundation
import StowExtensionSDK
import XCTest

@testable import StowCore

final class NotePlacementTests: XCTestCase {
    private let acme = PullRequestReference(owner: "acme", repository: "app", number: 1)
    private let beta = PullRequestReference(owner: "beta", repository: "lib", number: 2)

    private func key(_ reference: PullRequestReference) -> ModuleItemKey {
        ModuleItemKey(moduleID: GitHubModuleID.module, itemID: reference.id)
    }

    private func place(
        _ link: NoteLink?, onBoard: [PullRequestReference] = [], selection: OwnerSelection = OwnerSelection(),
        hides: Bool = false, pins: [PullRequestReference] = []
    ) -> NotePlace {
        notePlace(
            link, boardCards: Set(onBoard.map(key)), pinned: Set(pins.map(key)), selection: selection,
            hidesLinkedNotes: hides)
    }

    func testANoteSitsUnderItsCardWhileTheCardIsOnTheBoard() throws {
        XCTAssertEqual(place(.pullRequest(acme), onBoard: [acme, beta]), .card(key(acme)))
        XCTAssertEqual(place(.pullRequest(acme), onBoard: [beta]), .notes, "Its card left, so it moves to Notes")
        XCTAssertEqual(place(nil, onBoard: [acme]), .notes)
        XCTAssertEqual(place(.web(try XCTUnwrap(WebLink("https://example.com"))), onBoard: [acme]), .notes)
        let sample = NoteLink.moduleItem(ModuleItemLink(moduleID: "org.stow.sample", itemID: "1"))
        XCTAssertEqual(place(sample, onBoard: [acme]), .notes)
        let item = ModuleItemKey(moduleID: "org.stow.sample", itemID: "1")
        XCTAssertEqual(
            notePlace(sample, boardCards: [item], pinned: [], selection: OwnerSelection(), hidesLinkedNotes: false),
            .card(item), "Any module's card can hold notes")
    }

    func testOnlyTheHideSettingHidesANoteWhoseCardIsOffTheBoard() {
        let acmeOnly = OwnerSelection(["acme"])
        XCTAssertEqual(place(.pullRequest(beta), selection: acmeOnly), .notes, "Off by default")
        XCTAssertEqual(place(.pullRequest(beta), selection: acmeOnly, hides: true), .hidden)
        XCTAssertEqual(place(.pullRequest(acme), selection: acmeOnly, hides: true), .notes)
        XCTAssertEqual(place(.pullRequest(beta), selection: acmeOnly, hides: true, pins: [beta]), .notes)
        XCTAssertEqual(place(.pullRequest(beta), onBoard: [beta], selection: acmeOnly, hides: true), .card(key(beta)))
        XCTAssertEqual(place(nil, selection: acmeOnly, hides: true), .notes)
    }

    func testCardsWithNotesAlwaysShowAndCountTowardTheLimit() {
        let cards = (1...5).map {
            BoardCard(
                moduleID: "org.stow.test",
                card: ModuleCard(id: "\($0)", sectionID: "waiting", title: "Synthetic \($0)"), isPinned: $0 == 4)
        }
        let listed = SectionCards(cards, layout: BoardLayout(), keeping: [cards[4].id], expanded: false)
        XCTAssertEqual(listed.groups.flatMap { $0.cards.map(\.card.id) }, ["1", "4", "5"])
        XCTAssertEqual(listed.moreCount, 2)
    }
}
