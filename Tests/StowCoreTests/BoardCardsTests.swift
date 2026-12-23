import Foundation
import StowExtensionSDK
import XCTest

@testable import StowCore

final class BoardCardsTests: XCTestCase {
    private func card(_ number: Int, updated minutesAgo: Double, pinned: Bool = false) -> BoardCard {
        repositoryCard("example", "desktop", number, updated: minutesAgo, pinned: pinned)
    }

    private func repositoryCard(
        _ owner: String, _ repository: String, _ number: Int, updated minutesAgo: Double? = nil, pinned: Bool = false
    ) -> BoardCard {
        let updated = Date(timeIntervalSince1970: 1_800_000_000 - (minutesAgo ?? Double(number)) * 60)
        return BoardCard(
            moduleID: "org.stow.test",
            card: ModuleCard(
                id: "\(number)", sectionID: "waiting", title: "Synthetic \(number)",
                timestamp: Timestamp("Active", updated), accentKey: "\(owner)/\(repository)".lowercased(),
                facetValues: [BoardFacet.owner: owner, BoardFacet.repository: "\(owner)/\(repository)"]),
            isPinned: pinned)
    }

    private func ownedCard(_ owner: String, _ number: Int, pinned: Bool = false) -> BoardCard {
        repositoryCard(owner, "kit", number, pinned: pinned)
    }

    private func numbers(_ cards: [BoardCard]) -> [Int] { cards.compactMap { Int($0.card.id) } }
    private func numbers(_ listed: SectionCards) -> [[Int]] { listed.groups.map { numbers($0.cards) } }

    func testPinnedCardsComeFirstAndEachPartKeepsNewestFirst() {
        var cards = [
            card(1, updated: 5), card(2, updated: 50, pinned: true), card(3, updated: 1),
            card(4, updated: 90, pinned: true),
        ]
        XCTAssertEqual(numbers(pinnedFirst(cards)), [2, 4, 3, 1])
        for index in cards.indices { cards[index].isPinned = false }
        XCTAssertEqual(numbers(pinnedFirst(cards)), [3, 1, 2, 4])
    }

    func testPinnedCardsCountTowardTheLimitButAlwaysShow() {
        let cards = (1...6).map { card($0, updated: Double($0)) }
        func pinning(_ pins: ClosedRange<Int>) -> [BoardCard] {
            (1...6).map { card($0, updated: Double($0), pinned: pins.contains($0)) }
        }
        var layout = BoardLayout()
        layout.visiblePullRequests = 3
        // One pin leaves room for two more cards before Show more.
        let onePin = layout.visibleCards(pinning(6...6), expanded: false)
        XCTAssertEqual(numbers(onePin.shown), [1, 2, 6])
        XCTAssertEqual(onePin.hidden, 3)
        // More pins than the limit all show, and nothing else does until Show more.
        let manyPins = layout.visibleCards(pinning(3...6), expanded: false)
        XCTAssertEqual(numbers(manyPins.shown), [3, 4, 5, 6])
        XCTAssertEqual(manyPins.hidden, 2)
        let expanded = layout.visibleCards(pinning(6...6), expanded: true)
        XCTAssertEqual(expanded.shown.count, 6)
        XCTAssertEqual(expanded.hidden, 0)
        layout.visiblePullRequests = 0
        XCTAssertEqual(layout.visibleCards(cards, expanded: false).hidden, 0, "0 shows every card")
    }

    func testGroupingAddsOwnerSubheadingsAndShowMoreCountsPerSection() {
        // Waiting cards, newest first: beta, acme, beta, acme, beta.
        let waiting = pinnedFirst(
            [
                ownedCard("beta", 1), ownedCard("acme", 2), ownedCard("beta", 3), ownedCard("acme", 4),
                ownedCard("beta", 5),
            ])
        XCTAssertEqual(numbers(waiting), [1, 2, 3, 4, 5])
        var layout = BoardLayout()

        // Off by default: one list, three cards, and Show 2 more, as before.
        var listed = SectionCards(waiting, layout: layout, expanded: false)
        XCTAssertEqual(listed.groups.map(\.name), [nil])
        XCTAssertEqual(numbers(listed), [[1, 2, 3]])
        XCTAssertEqual(listed.moreCount, 2)

        layout.groupByOwner = true
        listed = SectionCards(waiting, layout: layout, expanded: false)
        XCTAssertEqual(listed.groups.map(\.name), ["acme", "beta"])
        XCTAssertEqual(listed.groups.map(\.count), [2, 3], "Each subheading counts its owner's cards in the section")
        XCTAssertEqual(numbers(listed), [[2, 4], [1]], "Cards keep their order within each owner")
        XCTAssertEqual(listed.moreCount, 2, "Show more still counts cards per section")
        listed = SectionCards(waiting, layout: layout, expanded: true)
        XCTAssertEqual(numbers(listed), [[2, 4], [1, 3, 5]])
        XCTAssertEqual(listed.moreCount, 0)

        layout.ownerOrder = .mostCards
        listed = SectionCards(waiting, layout: layout, expanded: false)
        XCTAssertEqual(
            listed.groups.map(\.name), ["beta"], "An owner whose cards are all after Show more waits for it")
        XCTAssertEqual(numbers(listed), [[1, 3, 5]])
        XCTAssertEqual(listed.moreCount, 2)
    }

    func testGroupingByRepositoryAddsASubheadingForEachRepository() {
        let waiting = [
            repositoryCard("beta", "Kit", 1), repositoryCard("acme", "web", 2), repositoryCard("beta", "kit", 3),
            repositoryCard("acme", "api", 4), repositoryCard("beta", "app", 5), repositoryCard("acme", "web", 6),
        ]
        var layout = BoardLayout()
        layout.groupByRepository = true
        layout.groupByOwner = true

        var listed = SectionCards(waiting, layout: layout, expanded: true)
        XCTAssertEqual(
            listed.groups.map(\.name),
            ["acme/api", "acme/web", "beta/app", "beta/Kit"], "By organization, then repository, ignoring case")
        XCTAssertEqual(numbers(listed), [[4], [2, 6], [5], [1, 3]], "Cards keep their order in each repository")
        XCTAssertEqual(listed.groups.map(\.accentKey), ["acme/api", "acme/web", "beta/app", "beta/kit"])

        listed = SectionCards(waiting, layout: layout, expanded: false)
        XCTAssertEqual(numbers(listed), [[4], [2, 6]], "Show more still counts cards per section")
        XCTAssertEqual(listed.groups.map(\.count), [1, 2], "Each subheading counts its repository's cards")
        XCTAssertEqual(listed.moreCount, 3)

        layout.ownerOrder = .mostCards
        listed = SectionCards(waiting, layout: layout, expanded: true)
        XCTAssertEqual(numbers(listed), [[2, 6], [1, 3], [4], [5]], "The busiest repository leads")
    }

    func testRepositoryGroupingDecodesLenientlyAndOlderLayoutsLeaveItOff() throws {
        let older = try JSONDecoder().decode(BoardLayout.self, from: Data(#"{"groupByOwner":true}"#.utf8))
        XCTAssertFalse(older.groupByRepository)
        XCTAssertTrue(older.groupByOwner)
        let unreadable = try JSONDecoder().decode(BoardLayout.self, from: Data(#"{"groupByRepository":"yes"}"#.utf8))
        XCTAssertFalse(unreadable.groupByRepository)
        var layout = BoardLayout()
        layout.groupByRepository = true
        XCTAssertEqual(try JSONDecoder().decode(BoardLayout.self, from: JSONEncoder().encode(layout)), layout)
    }

    func testPinnedCardsStayAboveShowMoreInSectionCards() {
        let waiting = pinnedFirst((1...5).map { ownedCard("acme", $0, pinned: $0 == 5) })
        XCTAssertEqual(numbers(waiting), [5, 1, 2, 3, 4], "A pinned card moves to the top")
        let listed = SectionCards(waiting, layout: BoardLayout(), expanded: false)
        // The pin counts toward the three cards before Show more.
        XCTAssertEqual(numbers(listed), [[5, 1, 2]])
        XCTAssertEqual(listed.moreCount, 2)
    }

    func testCardsWithoutAFacetComeFirstUnderNoSubheading() {
        var plain = card(9, updated: 9)
        plain.card.facetValues = [:]
        var layout = BoardLayout()
        layout.groupByOwner = true
        let listed = SectionCards([ownedCard("beta", 1), plain, ownedCard("acme", 2)], layout: layout, expanded: true)
        XCTAssertEqual(listed.groups.map(\.name), [nil, "acme", "beta"])
        XCTAssertEqual(numbers(listed), [[9], [2], [1]])
    }

    func testABadgeCountsWhatIsNewSinceTheCardWasSeen() {
        let seen = Date(timeIntervalSince1970: 1_700_000_000)
        let additions = [seen.addingTimeInterval(-60), seen.addingTimeInterval(60), seen.addingTimeInterval(120)]
        let open = CardBadge(count: 2, label: "2 open", additions: additions, additionNoun: "comment")
        XCTAssertEqual(
            open.summary(seenAt: seen),
            BadgeSummary(count: 2, newCount: 2, accessibilityLabel: "2 open, 2 new comments"))
        XCTAssertEqual(
            open.summary(seenAt: nil), BadgeSummary(count: 2, newCount: 0, accessibilityLabel: "2 open"),
            "Nothing is new on a card never seen")
        let quiet = CardBadge(count: 0, label: "0 open", additions: additions, additionNoun: "comment")
        XCTAssertEqual(
            quiet.summary(seenAt: additions[1]),
            BadgeSummary(count: 0, newCount: 1, accessibilityLabel: "1 new comment"))
        XCTAssertNil(quiet.summary(seenAt: nil), "Nothing to show is no badge, never 0")
        XCTAssertNil(quiet.summary(seenAt: additions[2]))
    }
}
