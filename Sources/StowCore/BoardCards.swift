import Foundation

/// A section's cards in board order: pinned cards first, then the rest, each part most recently updated first.
public func pinnedFirst(_ cards: [PullRequestSnapshot], pins: [PullRequestReference]) -> [PullRequestSnapshot] {
    let pinned = Set(pins.map(\.id))
    let newestFirst = cards.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
    return newestFirst.filter { pinned.contains($0.reference.id) }
        + newestFirst.filter { !pinned.contains($0.reference.id) }
}

extension BoardLayout {
    /// The cards that show before Show more, in the order given. Pinned cards and the cards in `keeping` count toward
    /// the section's limit but always show, and the rest fill the room left. `hidden` counts the cards after Show more.
    public func visibleCards(
        _ cards: [PullRequestSnapshot], pins: [PullRequestReference], keeping: Set<String> = [], expanded: Bool
    ) -> (shown: [PullRequestSnapshot], hidden: Int) {
        let pinned = Set(pins.map(\.id)).union(keeping)
        let pinnedCount = cards.filter { pinned.contains($0.reference.id) }.count
        var room = max(0, shownPullRequests(of: cards.count, expanded: expanded) - pinnedCount)
        let shown = cards.filter { card in
            if pinned.contains(card.reference.id) { return true }
            guard room > 0 else { return false }
            room -= 1
            return true
        }
        return (shown, cards.count - shown.count)
    }
}

/// A pull-request section's cards as the board lists them: under organization or repository subheadings when
/// Settings → Board groups them, and only as many as show before Show more, which still counts cards per section.
public struct SectionCards: Sendable {
    public struct Group: Identifiable, Sendable {
        /// The subheading's organization, or nil while the board does not group cards.
        public let owner: String?
        /// The subheading's repository while the board groups by repository.
        public let repository: PullRequestReference?
        /// The group's cards in the section, counting those after Show more.
        public let count: Int
        /// The cards that show, in the section's order.
        public let cards: [PullRequestSnapshot]
        public var id: String { repository?.repositoryKey ?? owner?.lowercased() ?? "" }
    }

    /// Groups with at least one card showing; a group whose cards all come after Show more waits for it.
    public let groups: [Group]
    /// The cards after Show more.
    public let moreCount: Int

    /// Pinned cards and the cards in `keeping` always show and count toward the section's limit.
    public init(
        _ cards: [PullRequestSnapshot], layout: BoardLayout, pins: [PullRequestReference], keeping: Set<String> = [],
        expanded: Bool
    ) {
        let grouped: [(owner: String?, repository: PullRequestReference?, cards: [PullRequestSnapshot])] =
            if layout.groupByRepository {
                groupedByRepository(cards, order: layout.ownerOrder).map { ($0.reference.owner, $0.reference, $0.cards) }
            } else if layout.groupByOwner {
                groupedByOwner(cards, order: layout.ownerOrder).map { ($0.owner, nil, $0.cards) }
            } else {
                [(nil, nil, cards)]
            }
        let visible = layout.visibleCards(grouped.flatMap { $0.cards }, pins: pins, keeping: keeping, expanded: expanded)
        let shownIDs = Set(visible.shown.map(\.id))
        moreCount = visible.hidden
        groups = grouped.compactMap { owner, repository, groupCards in
            let shown = groupCards.filter { shownIDs.contains($0.id) }
            return shown.isEmpty
                ? nil : Group(owner: owner, repository: repository, count: groupCards.count, cards: shown)
        }
    }
}
