import Foundation

/// Where the board shows a note.
public enum NotePlace: Hashable, Sendable {
    /// Right after the card with this ID.
    case card(String)
    /// In the Notes section.
    case notes
    /// Nowhere on the board, while an owner filter hides notes linked to its pull request.
    case hidden
}

/// A note linked to a card on the board sits under that card. Any other note is in Notes, unless its pull request's
/// owner is filtered out, the setting hides such notes, and the card isn't pinned.
public func notePlace(
    _ link: NoteLink?, boardCardIDs: Set<String>, selection: OwnerSelection, hidesLinkedNotes: Bool,
    pins: [PullRequestReference]
) -> NotePlace {
    guard let reference = link?.pullRequest else { return .notes }
    if boardCardIDs.contains(reference.id) { return .card(reference.id) }
    if pins.contains(reference)
        || isNoteShown(linkedTo: reference, selection: selection, hidesLinkedNotes: hidesLinkedNotes)
    {
        return .notes
    }
    return .hidden
}
