import Foundation

/// Where the board shows a note.
public enum NotePlace: Hashable, Sendable {
    /// Right after this card.
    case card(ModuleItemKey)
    /// In the Notes section.
    case notes
    /// Nowhere on the board, while an owner filter hides notes linked to its pull request.
    case hidden
}

extension NoteLink {
    /// The item the note is about, or nil for a web page.
    public var item: ModuleItemKey? {
        switch self {
        case .pullRequest(let reference): ModuleItemKey(moduleID: GitHubModuleID.module, itemID: reference.id)
        case .moduleItem(let item): ModuleItemKey(moduleID: item.moduleID, itemID: item.itemID)
        case .web: nil
        }
    }
}

/// A note linked to a card on the board sits under that card. Any other note is in Notes, unless its pull request's
/// owner is filtered out, the setting hides such notes, and the item isn't pinned.
public func notePlace(
    _ link: NoteLink?, boardCards: Set<ModuleItemKey>, pinned: Set<ModuleItemKey>, selection: OwnerSelection,
    hidesLinkedNotes: Bool
) -> NotePlace {
    guard let item = link?.item else { return .notes }
    if boardCards.contains(item) { return .card(item) }
    if pinned.contains(item)
        || isNoteShown(linkedTo: link?.pullRequest, selection: selection, hidesLinkedNotes: hidesLinkedNotes)
    {
        return .notes
    }
    return .hidden
}
