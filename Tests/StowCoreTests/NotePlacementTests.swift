import Foundation
import XCTest

@testable import StowCore

final class NotePlacementTests: XCTestCase {
    private let acme = PullRequestReference(owner: "acme", repository: "app", number: 1)
    private let beta = PullRequestReference(owner: "beta", repository: "lib", number: 2)

    private func place(
        _ link: NoteLink?, onBoard: [PullRequestReference] = [], selection: OwnerSelection = OwnerSelection(),
        hides: Bool = false, pins: [PullRequestReference] = []
    ) -> NotePlace {
        notePlace(
            link, boardCardIDs: Set(onBoard.map(\.id)), selection: selection, hidesLinkedNotes: hides, pins: pins)
    }

    func testANoteSitsUnderItsCardWhileTheCardIsOnTheBoard() throws {
        XCTAssertEqual(place(.pullRequest(acme), onBoard: [acme, beta]), .card(acme.id))
        XCTAssertEqual(place(.pullRequest(acme), onBoard: [beta]), .notes, "Its card left, so it moves to Notes")
        XCTAssertEqual(place(nil, onBoard: [acme]), .notes)
        XCTAssertEqual(place(.web(try XCTUnwrap(WebLink("https://example.com"))), onBoard: [acme]), .notes)
        XCTAssertEqual(
            place(.moduleItem(ModuleItemLink(moduleID: "org.stow.sample", itemID: "1")), onBoard: [acme]), .notes)
    }

    func testOnlyTheHideSettingHidesANoteWhoseCardIsOffTheBoard() {
        let acmeOnly = OwnerSelection(["acme"])
        XCTAssertEqual(place(.pullRequest(beta), selection: acmeOnly), .notes, "Off by default")
        XCTAssertEqual(place(.pullRequest(beta), selection: acmeOnly, hides: true), .hidden)
        XCTAssertEqual(place(.pullRequest(acme), selection: acmeOnly, hides: true), .notes)
        XCTAssertEqual(place(.pullRequest(beta), selection: acmeOnly, hides: true, pins: [beta]), .notes)
        XCTAssertEqual(place(.pullRequest(beta), onBoard: [beta], selection: acmeOnly, hides: true), .card(beta.id))
        XCTAssertEqual(place(nil, selection: acmeOnly, hides: true), .notes)
    }

    func testCardsWithNotesAlwaysShowAndCountTowardTheLimit() {
        let cards = (1...5).map {
            PullRequestSnapshot(
                reference: .init(owner: "acme", repository: "kit", number: $0), title: "Synthetic \($0)")
        }
        let listed = SectionCards(
            cards, layout: BoardLayout(), pins: [cards[3].reference], keeping: [cards[4].id], expanded: false)
        XCTAssertEqual(listed.groups.flatMap { $0.cards.map(\.reference.number) }, [1, 4, 5])
        XCTAssertEqual(listed.moreCount, 2)
    }
}
