import Foundation
import Observation
import StowCore
import StowExtensionSDK
import StowExtensions

// MARK: Cards

extension AppStore {
    /// The module's cards, dismissed and filtered ones too, drawn again only when what they show changes. A module
    /// that's off has none.
    func cards(of moduleID: String) -> [BoardCard] {
        enabledModules.contains(moduleID) ? drawnCards(of: moduleID) : []
    }

    private func drawnCards(of moduleID: String) -> [BoardCard] {
        let run = run(of: moduleID)
        let isGitHub = moduleID == GitHubModuleID.module
        let inputs = ModuleInputs(
            github: isGitHub ? base.githubInputs : nil, slot: isGitHub ? nil : slot(of: moduleID).drawn,
            state: isGitHub ? nil : try? base.moduleState(of: moduleID), memory: run.memory, isStale: run.isStale)
        if let drawn = run.drawn, drawn.inputs == inputs { return drawn.cards }
        let pinned = Set(slot(of: moduleID).pins.map(\.itemID))
        let board: ModuleBoard
        if let request = try? request(for: moduleID),
            case .success(let fresh) = modules.render(request, moduleID: moduleID)
        {
            board = fresh
        } else {
            // Cards that can't be drawn show as they were, without saying how things stand now.
            board = ModuleBoard(cards: run.drawn?.cards.map(\.card) ?? []).unconfirmed
        }
        let cards = board.cards.map { BoardCard(moduleID: moduleID, card: $0, isPinned: pinned.contains($0.id)) }
        run.drawn = (inputs, cards)
        return cards
    }

    /// The cards a profile may save something about. While it keeps only its selected owners on disk, other owners'
    /// cards stay in memory.
    func savedCards(of moduleID: String) -> [BoardCard] {
        let cards = drawnCards(of: moduleID)
        return base.keepsOnlySelectedOwners ? cards.filter { isShown($0, selection: base.ownerSelection) } : cards
    }

    private var allCards: [BoardCard] { enabledModules.flatMap(cards(of:)) }

    private var dismissedItems: Set<ModuleItemKey> {
        Set(
            enabledModules.flatMap { id in
                base.dismissedItemIDs(of: id).map { ModuleItemKey(moduleID: id, itemID: $0) }
            })
    }

    /// The cards the board lists, in any section. The owner selection leaves out other owners' cards, except pinned
    /// ones, and never changes the section a card is in.
    var boardCards: [BoardCard] {
        let dismissed = dismissedItems
        return allCards.filter { !dismissed.contains($0.id) && isShown($0, selection: base.ownerSelection) }
    }

    /// A section's cards: pinned ones first, then the rest, each part newest first.
    func cards(in sectionID: String) -> [BoardCard] {
        pinnedFirst(boardCards.filter { $0.card.sectionID == sectionID })
    }

    /// What the board lists, leaving out the modules in windows of their own; or what such a window lists.
    func boardRows(inWindowOf moduleID: String? = nil) -> [BoardRow] {
        let order = base.boardLayout.order
        if let moduleID {
            return (order.compactMap { section($0, from: [moduleID]) } + ownSections(of: moduleID)).map(BoardRow.cards)
        }
        let onBoard = enabledModules.filter { !isInWindow($0) }
        var windows = enabledModules.filter(isInWindow)
        var rows: [BoardRow] = []
        for section in order {
            if section == .notes { rows.append(.notes) }
            if let index = windows.firstIndex(where: { spec(for: section, in: $0) != nil }) {
                rows.append(.window(moduleID: windows.remove(at: index)))
            }
            if let filled = self.section(section, from: onBoard) { rows.append(.cards(filled)) }
        }
        for id in enabledModules {
            if windows.contains(id) { rows.append(.window(moduleID: id)) }
            if onBoard.contains(id) { rows += ownSections(of: id).map(BoardRow.cards) }
        }
        return rows
    }

    /// One of the board's own sections as these modules fill it, or every module that's on. Nil while none has it, or
    /// while it's empty with nothing to say.
    func section(_ section: BoardLayout.Section, from moduleIDs: [String]? = nil) -> BoardCardSection? {
        let moduleIDs = moduleIDs ?? enabledModules
        if section == .watching {
            let cards = cards(in: watchingSectionID).filter { moduleIDs.contains($0.moduleID) }
            guard let moduleID = cards.first?.moduleID else { return nil }
            let isShared = cards.contains { $0.moduleID != moduleID }
            return BoardCardSection(
                id: section.rawValue, title: section.title, moduleID: isShared ? nil : moduleID, cards: cards)
        }
        for id in moduleIDs {
            if let spec = spec(for: section, in: id) { return filled(spec, by: id) }
        }
        return nil
    }

    private func spec(for section: BoardLayout.Section, in moduleID: String) -> ModuleSectionSpec? {
        manifest(of: moduleID)?.sections.first { $0.id == section.rawValue }
    }

    /// The sections modules add after the board's own, in the modules' order.
    var moduleSections: [BoardCardSection] { enabledModules.flatMap(ownSections) }

    private func ownSections(of moduleID: String) -> [BoardCardSection] {
        (manifest(of: moduleID)?.sections ?? []).filter { BoardLayout.Section(rawValue: $0.id) == nil }
            .compactMap { filled($0, by: moduleID) }
    }

    private func filled(_ spec: ModuleSectionSpec, by moduleID: String) -> BoardCardSection? {
        let cards = cards(in: spec.id)
        guard !cards.isEmpty || spec.emptyText != nil else { return nil }
        return BoardCardSection(
            id: spec.id, title: spec.title, moduleID: moduleID,
            emptyText: cards.isEmpty ? emptyText(of: spec, by: moduleID) : nil,
            raisesAttention: spec.raisesAttention, cards: cards)
    }

    /// What an empty section says. Only a refresh that brought everything says there is nothing.
    private func emptyText(of spec: ModuleSectionSpec, by moduleID: String) -> String? {
        let run = run(of: moduleID)
        if run.isStale { return run.isRefreshing ? "Checking…" : "Not refreshed." }
        if run.isIncomplete { return "Nothing found, but the last refresh was incomplete." }
        let dismissed = dismissedItems
        let isFiltered = cards(of: moduleID).contains { $0.card.sectionID == spec.id && !dismissed.contains($0.id) }
        return isFiltered ? "Nothing from the selected organizations." : spec.emptyText
    }

    /// Where the board shows each note. A note on a card the board lists sits under it. With Settings → Modules →
    /// Hide notes linked to hidden organizations on, a note linked to another owner's card that isn't listed or pinned
    /// hides; hiding never closes a detached note's window.
    var boardNotes: BoardNotes {
        let listed = Set(boardCards.map(\.id))
        let pinned = Set(allCards.filter(\.isPinned).map(\.id))
        // Without owners to choose from there is no control to show the selection, so it hides nothing.
        let hides = hasOwners && base.boardLayout.hidesNotesForHiddenOwners
        var placed = BoardNotes()
        for note in notes {
            switch notePlace(
                note.link, boardCards: listed, pinned: pinned, selection: base.ownerSelection, hidesLinkedNotes: hides)
            {
            case .card(let item): placed.underCards[item, default: []].append(note)
            case .notes: placed.listed.append(note)
            case .hidden: placed.hiddenCount += 1
            }
        }
        return placed
    }

    /// The notes the Notes section lists.
    var visibleNotes: [NoteModel] { boardNotes.listed }

    /// The card on the board, or in a module's own window, that the note sits under.
    func card(holding id: UUID) -> BoardCard? {
        note(id)?.link?.item.flatMap { item in boardCards.first { $0.id == item } }
    }

    /// The section that holds the note, by its section ID.
    func sectionID(holding id: UUID) -> String {
        guard let card = card(holding: id) else { return BoardLayout.Section.notes.rawValue }
        let sectionID = card.card.sectionID
        return sectionID == watchingSectionID ? BoardLayout.Section.watching.rawValue : sectionID
    }

    /// Every module's dismissed items, also while it's off, with the titles Stow still knows.
    var dismissedCards: [(item: ModuleItemKey, title: String)] {
        moduleIDs.flatMap { id -> [(item: ModuleItemKey, title: String)] in
            let dismissed = slot(of: id).dismissedItemIDs
            guard !dismissed.isEmpty else { return [] }
            let titles = Dictionary(knownTitles(of: id), uniquingKeysWith: { first, _ in first })
            return dismissed.map { (ModuleItemKey(moduleID: id, itemID: $0), titles[$0] ?? $0) }
        }
    }

    /// The titles of a module's cards by item ID. A module that's off draws nothing, so its last cards answer.
    private func knownTitles(of moduleID: String) -> [(String, String)] {
        if isModuleOn(moduleID) { return drawnCards(of: moduleID).map { ($0.card.id, $0.card.title) } }
        if moduleID == GitHubModuleID.module { return base.pullRequests.map { ($0.reference.id, $0.title) } }
        return (run(of: moduleID).drawn?.cards ?? []).map { ($0.card.id, $0.card.title) }
    }
}

// MARK: Owners

extension AppStore {
    /// True while a module that's on has cards that belong to owners.
    private var hasOwners: Bool {
        enabledModules.contains { manifest(of: $0)?.facets.contains { $0.id == BoardFacet.owner } == true }
    }

    /// The owners the owner control lists: from the cards and the selection, with counts of cards that are not
    /// dismissed. While the profile keeps only its selected owners on disk, other owners' counts come from the
    /// latest refresh, kept in memory.
    var ownerSummaries: [OwnerSummary] {
        StowCore.ownerSummaries(
            cards: allCards, dismissed: dismissedItems, selection: base.ownerSelection,
            order: base.boardLayout.ownerOrder)
    }

    /// The board header shows the owner control with cards from more than one owner, whenever a selection is active,
    /// so it never hides cards silently, or always when Settings → Modules asks.
    var showsOwnerControl: Bool {
        guard hasOwners else { return false }
        let dismissed = dismissedItems
        return StowCore.showsOwnerControl(
            cards: allCards.filter { !dismissed.contains($0.id) }, selection: base.ownerSelection,
            alwaysShow: base.boardLayout.alwaysShowOwnerControl)
    }

    /// Chooses whose cards show, and saves. A profile that keeps only its selected owners on disk also refreshes at
    /// once, so an owner just added gets its cards.
    func setOwnerSelection(_ selection: OwnerSelection) {
        guard selection != base.ownerSelection else { return }
        base.ownerSelection = selection
        followInEveryModule(.facetSelections)
        changed()
        if base.keepsOnlySelectedOwners { runOwned { await $0.refresh() } }
    }

    /// Settings → Modules → Keep only selected organizations on disk. Turning it on takes other owners' cards out of
    /// the saved state at once, keeping pins; turning it off saves the cards held in memory again.
    func setKeepsOnlySelectedOwners(_ keeps: Bool) {
        guard keeps != base.keepsOnlySelectedOwners else { return }
        base.keepsOnlySelectedOwners = keeps
        followInEveryModule(.configuration)
        changed()
    }
}
