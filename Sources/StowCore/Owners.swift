import Foundation

// Owner rules. These only decide what is visible; they never touch classification, refresh, dismissals, or pins.
// Owners compare ignoring case and display as GitHub spells them on the cards.

public struct OwnerSummary: Equatable, Sendable {
    public var owner: String
    public var cardCount: Int
    public var isSelected: Bool

    public init(owner: String, cardCount: Int, isSelected: Bool) {
        self.owner = owner
        self.cardCount = cardCount
        self.isSelected = isSelected
    }
}

/// Known owners come from the cards, dismissed or not, and the selection. Counts cover cards that are not dismissed.
public func ownerSummaries(
    cards: [BoardCard], dismissed: Set<ModuleItemKey>, selection: OwnerSelection, order: BoardLayout.OwnerOrder
) -> [OwnerSummary] {
    var spelling: [String: String] = [:]
    var counts: [String: Int] = [:]
    // Card spelling wins, then the stored selection.
    for card in cards {
        guard let owner = card.owner else { continue }
        let key = owner.lowercased()
        if spelling[key] == nil { spelling[key] = owner }
        if !dismissed.contains(card.id) { counts[key, default: 0] += 1 }
    }
    for owner in selection.owners where spelling[owner.lowercased()] == nil { spelling[owner.lowercased()] = owner }
    let summaries = spelling.map { key, owner in
        OwnerSummary(owner: owner, cardCount: counts[key] ?? 0, isSelected: selection.contains(owner))
    }
    return summaries.sorted { lhs, rhs in
        if order == .mostCards, lhs.cardCount != rhs.cardCount { return lhs.cardCount > rhs.cardCount }
        return namePrecedes(lhs.owner, rhs.owner)
    }
}

/// A card shows when no owner is selected, its owner is selected, it has no owner, or it is pinned.
public func isShown(_ card: BoardCard, selection: OwnerSelection) -> Bool {
    guard !selection.isAll, !card.isPinned, let owner = card.owner else { return true }
    return selection.contains(owner)
}

/// The control shows whenever a filter is active, so a selection never hides cards silently.
public func showsOwnerControl(cards: [BoardCard], selection: OwnerSelection, alwaysShow: Bool) -> Bool {
    if alwaysShow || !selection.isAll { return true }
    return Set(cards.compactMap { $0.owner?.lowercased() }).count > 1
}

/// Standalone notes always show. Linked notes hide only when the setting is on and their owner is not selected.
public func isNoteShown(_ note: Note, selection: OwnerSelection, hidesLinkedNotes: Bool) -> Bool {
    isNoteShown(linkedTo: note.pullRequest, selection: selection, hidesLinkedNotes: hidesLinkedNotes)
}

/// Whether a note with this link shows, by the same rule as `isNoteShown(_:selection:hidesLinkedNotes:)`.
public func isNoteShown(linkedTo reference: PullRequestReference?, selection: OwnerSelection, hidesLinkedNotes: Bool)
    -> Bool
{
    guard hidesLinkedNotes, let reference else { return true }
    return selection.isAll || selection.contains(reference.owner)
}

extension OwnerSelection {
    /// Why `login` can't be an owner in Add organization…, or nil when it is a GitHub login.
    public static func problem(with login: String) -> String? {
        if OwnerSelection.isValidLogin(login) { return nil }
        if login.isEmpty { return "Enter the GitHub login of an organization or user." }
        let usesAllowedCharacters = login.unicodeScalars.allSatisfy {
            $0 == "-" || $0 == "_" || ($0.isASCII && CharacterSet.alphanumerics.contains($0))
        }
        if !usesAllowedCharacters { return "A GitHub login uses only letters from A to Z, numbers, hyphens, and underscores." }
        if login.count > 39 { return "A GitHub login has at most 39 characters." }
        return "A GitHub login can’t start or end with a hyphen or underscore, or have two in a row."
    }

    /// The selection with `owner` added. An owner already selected, ignoring case, keeps its spelling.
    public func adding(_ owner: String) -> OwnerSelection { OwnerSelection(owners + [owner]) }

    /// The selection with `owner` added, or taken out when it is selected. Taking out the last owner selects All
    /// organizations.
    public func toggling(_ owner: String) -> OwnerSelection {
        guard contains(owner) else { return adding(owner) }
        return OwnerSelection(owners.filter { $0.caseInsensitiveCompare(owner) != .orderedSame })
    }
}
