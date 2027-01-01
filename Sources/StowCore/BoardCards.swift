import Foundation
import StowExtensionSDK

/// An item on the board: the module it comes from and its ID within that module.
public struct ModuleItemKey: Hashable, Sendable {
    public var moduleID: String
    public var itemID: String

    public init(moduleID: String, itemID: String) {
        self.moduleID = moduleID
        self.itemID = itemID
    }
}

/// The facets the board filters and groups cards by. Any module can fill them in.
public enum BoardFacet {
    /// Who a card belongs to, such as a GitHub organization.
    public static let owner = "owner"
    /// The owner and the repository, such as "example/desktop".
    public static let repository = "repository"
}

/// A module's card on the board.
public struct BoardCard: Equatable, Sendable, Identifiable {
    public var moduleID: String
    public var card: ModuleCard
    public var isPinned: Bool

    public init(moduleID: String, card: ModuleCard, isPinned: Bool = false) {
        self.moduleID = moduleID
        self.card = card
        self.isPinned = isPinned
    }

    public var id: ModuleItemKey { ModuleItemKey(moduleID: moduleID, itemID: card.id) }
    public var owner: String? { card.facetValues[BoardFacet.owner] }
    public var pin: ModulePin { ModulePin(itemID: card.id, data: card.pinData) }
}

/// What a card shows for its badge: the count, and what others added since the card was last seen.
public struct BadgeSummary: Equatable, Sendable {
    public var count: Int
    public var newCount: Int
    /// What VoiceOver reads, such as "2 unresolved conversations, 1 new comment".
    public var accessibilityLabel: String
}

extension CardBadge {
    /// Nil with nothing to show. Nothing is new on a card never seen.
    public func summary(seenAt: Date?) -> BadgeSummary? {
        let new = seenAt.map { seenAt in additions.filter { $0 > seenAt }.count } ?? 0
        guard count > 0 || new > 0 else { return nil }
        let parts = [
            count > 0 ? label : nil, new > 0 ? "\(new) new \(additionNoun)\(new == 1 ? "" : "s")" : nil,
        ]
        return BadgeSummary(
            count: count, newCount: new, accessibilityLabel: parts.compactMap { $0 }.joined(separator: ", "))
    }
}

/// A section's cards in board order: pinned cards first, then the rest, each part most recently updated first.
public func pinnedFirst(_ cards: [BoardCard]) -> [BoardCard] {
    let newestFirst = cards.sorted {
        ($0.card.timestamp?.date ?? .distantPast) > ($1.card.timestamp?.date ?? .distantPast)
    }
    return newestFirst.filter(\.isPinned) + newestFirst.filter { !$0.isPinned }
}

extension BoardLayout {
    /// The cards that show before Show more, in the order given. Pinned cards and the cards in `keeping` count toward
    /// the section's limit but always show, and the rest fill the room left. `hidden` counts the cards after Show more.
    public func visibleCards(
        _ cards: [BoardCard], keeping: Set<ModuleItemKey> = [], expanded: Bool
    ) -> (shown: [BoardCard], hidden: Int) {
        func isKept(_ card: BoardCard) -> Bool { card.isPinned || keeping.contains(card.id) }
        var room = max(0, shownPullRequests(of: cards.count, expanded: expanded) - cards.filter(isKept).count)
        let shown = cards.filter { card in
            if isKept(card) { return true }
            guard room > 0 else { return false }
            room -= 1
            return true
        }
        return (shown, cards.count - shown.count)
    }
}

/// A section's cards as the board lists them: under organization or repository subheadings when Settings → Modules
/// groups them, and only as many as show before Show more, which still counts cards per section.
public struct SectionCards: Sendable {
    public struct Group: Identifiable, Sendable {
        /// The subheading, such as "example" or "example/desktop", or nil for cards under none.
        public let name: String?
        /// Set while the board groups by repository, whose name takes its cards' accent color.
        public let accentKey: String?
        /// The group's cards in the section, counting those after Show more.
        public let count: Int
        /// The cards that show, in the section's order.
        public let cards: [BoardCard]
        public var id: String { name?.lowercased() ?? "" }
    }

    /// Groups with at least one card showing; a group whose cards all come after Show more waits for it.
    public let groups: [Group]
    /// The cards after Show more.
    public let moreCount: Int

    /// Pinned cards and the cards in `keeping` always show and count toward the section's limit.
    public init(
        _ cards: [BoardCard], layout: BoardLayout, keeping: Set<ModuleItemKey> = [], expanded: Bool
    ) {
        let grouped: [(name: String?, cards: [BoardCard])] =
            if layout.groupByRepository {
                groupedByFacet(cards, BoardFacet.repository, order: layout.ownerOrder)
            } else if layout.groupByOwner {
                groupedByFacet(cards, BoardFacet.owner, order: layout.ownerOrder)
            } else {
                [(nil, cards)]
            }
        let visible = layout.visibleCards(grouped.flatMap(\.cards), keeping: keeping, expanded: expanded)
        let shownIDs = Set(visible.shown.map(\.id))
        moreCount = visible.hidden
        groups = grouped.compactMap { name, groupCards in
            let shown = groupCards.filter { shownIDs.contains($0.id) }
            guard let first = shown.first else { return nil }
            let accentKey = layout.groupByRepository && name != nil ? first.card.accentKey : nil
            return Group(name: name, accentKey: accentKey, count: groupCards.count, cards: shown)
        }
    }
}

/// Cards grouped by a facet's value, ignoring case, keeping their order within each group and its first card's
/// spelling. With `.mostCards` the largest group leads; otherwise groups sort by name, "owner/repository" by owner
/// first. Cards without a value come before every group, under no name.
public func groupedByFacet(
    _ cards: [BoardCard], _ facet: String, order: BoardLayout.OwnerOrder
) -> [(name: String?, cards: [BoardCard])] {
    var ungrouped: [BoardCard] = []
    var groups: [(name: String, cards: [BoardCard])] = []
    var indexes: [String: Int] = [:]
    for card in cards {
        guard let name = card.card.facetValues[facet] else {
            ungrouped.append(card)
            continue
        }
        let key = name.lowercased()
        if let index = indexes[key] {
            groups[index].cards.append(card)
        } else {
            indexes[key] = groups.count
            groups.append((name, [card]))
        }
    }
    groups.sort { lhs, rhs in
        if order == .mostCards, lhs.cards.count != rhs.cards.count { return lhs.cards.count > rhs.cards.count }
        let (left, right) = (lhs.name.split(separator: "/"), rhs.name.split(separator: "/"))
        for (part, other) in zip(left, right) where part.lowercased() != other.lowercased() {
            return namePrecedes(String(part), String(other))
        }
        return left.count == right.count ? namePrecedes(lhs.name, rhs.name) : left.count < right.count
    }
    return (ungrouped.isEmpty ? [] : [(nil, ungrouped)]) + groups.map { ($0.name, $0.cards) }
}

/// Names sort as people read them, ignoring case.
func namePrecedes(_ lhs: String, _ rhs: String) -> Bool {
    let result = lhs.localizedCaseInsensitiveCompare(rhs)
    return result == .orderedSame ? lhs < rhs : result == .orderedAscending
}
