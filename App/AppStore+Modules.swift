import Foundation
import Observation
import StowCore
import StowExtensionSDK
import StowExtensions

/// One module in this profile this session: how its refreshes went, and what the host holds for it in memory.
@MainActor @Observable
final class ModuleRun {
    /// Tells this run's refreshes from another store's.
    let instanceID = UUID()
    /// The module's data that is never saved.
    var memory: JSONValue = .object([:])
    /// True until a refresh confirms the saved data this session, and again after one fails.
    var isStale: Bool
    var isRefreshing = false
    /// When the last refresh that didn't fail began.
    @ObservationIgnored var lastAttempt: ContinuousClock.Instant?
    /// The last refresh kept, and the newest request made by then. Any other request up to it began from older data.
    @ObservationIgnored var kept: (revision: UInt64, newestRequest: UInt64) = (0, 0)
    /// What the board says about the last refresh, when there is something to say.
    var message: String?
    /// The account the module reads as while it differs from the one this profile uses. Cleared when it reads as the
    /// profile's account again, or when the person chooses to use the current account here.
    var mismatch: ModuleIdentity?
    /// Pins, dismissals and saved state of a module the state file has no place for yet.
    var slot = ModuleSlot()
    var state = ModuleState()
    /// The cards last drawn, and what they were drawn from.
    @ObservationIgnored var drawn: (inputs: ModuleInputs, cards: [BoardCard])?
    /// Details fetched this session, with the newest refresh asked for by then.
    @ObservationIgnored var details: [String: (value: JSONValue, revision: UInt64)] = [:]

    init(isStale: Bool = true) { self.isStale = isStale }

    /// Forgets everything held in memory, as when the saved data is replaced.
    func forget() {
        memory = .object([:])
        isStale = true
        drawn = nil
        details = [:]
    }
}

/// What a module's cards are drawn from. Comparing it is quick, since its arrays share storage while unchanged.
struct ModuleInputs: Equatable {
    var github: AppState.GitHubInputs?
    var slot: ModuleSlot?
    var state: ModuleState?
    var memory: JSONValue
    var isStale: Bool
}

/// What the board, or a module's own window, lists from top to bottom.
enum BoardRow: Identifiable {
    case notes
    case cards(BoardCardSection)
    /// A module in its own window, where its first section would be.
    case window(moduleID: String)

    var id: String {
        switch self {
        case .notes: BoardLayout.Section.notes.rawValue
        case .cards(let section): section.id
        case .window(let moduleID): "window.\(moduleID)"
        }
    }
}

/// A board section the modules fill, with its cards in board order.
struct BoardCardSection: Identifiable {
    /// What the section is collapsed and expanded by.
    var id: String
    var title: String
    /// The module that fills it, or nil when several do.
    var moduleID: String?
    var emptyText: String?
    /// Marks the collapsed section while it has cards.
    var raisesAttention = false
    var cards: [BoardCard]
}

// MARK: Data

extension AppStore {
    /// GitHub when it's on, then the other modules this app has that are on.
    var enabledModules: [String] { AppStore.moduleIDs.filter(isModuleOn) }

    func run(of moduleID: String) -> ModuleRun { moduleRuns[moduleID] ?? ModuleRun() }

    func manifest(of moduleID: String) -> ModuleManifest? { modules.registry.manifests[moduleID] }

    func name(of moduleID: String) -> String { modules.registry.names[moduleID] ?? moduleID }

    /// The module's SF Symbol, or a puzzle piece when it names none that this Mac has.
    func symbol(of moduleID: String) -> String {
        guard let name = manifest(of: moduleID)?.symbol, let icon = ProfileIcon.validated(.symbol(name)),
            icon.displayable != nil
        else { return "puzzlepiece.extension" }
        return name
    }

    /// What the host holds for the module. GitHub's is in the saved state's own keys.
    func slot(of moduleID: String) -> ModuleSlot {
        if moduleID == GitHubModuleID.module { return base.githubSlot }
        var slot = run(of: moduleID).slot
        slot.configuration =
            base.moduleInstances.first { $0.moduleID == moduleID }?.configuration ?? slot.configuration
        return slot
    }

    func updateSlot(of moduleID: String, _ change: (inout ModuleSlot) -> Void) {
        var slot = slot(of: moduleID)
        change(&slot)
        if moduleID == GitHubModuleID.module { base.githubSlot = slot } else { run(of: moduleID).slot = slot }
    }

    private func request(for moduleID: String, revision: UInt64 = 0) throws -> ModuleRequest {
        let run = run(of: moduleID)
        let slot = slot(of: moduleID)
        return ModuleRequest(
            instanceID: run.instanceID, revision: revision, configuration: slot.configuration,
            data: ModuleData(
                state: moduleID == GitHubModuleID.module ? try base.githubState() : run.state, memory: run.memory),
            pins: slot.pins, facetSelections: slot.facetSelections, expectedIdentity: slot.identity,
            isStale: run.isStale)
    }

    /// Keeps a module's new data, and drops the seen dates of cards that aren't saved any more.
    func keep(_ data: ModuleData, of moduleID: String) throws {
        let run = run(of: moduleID)
        if moduleID == GitHubModuleID.module { try base.setGitHubState(data.state) } else { run.state = data.state }
        run.memory = data.memory
        let seenAt = slot(of: moduleID).seenAt
        guard !seenAt.isEmpty else { return }
        let saved = Set(savedCards(of: moduleID).map(\.card.id))
        let kept = seenAt.filter { saved.contains($0.key) }
        if kept.count != seenAt.count { updateSlot(of: moduleID) { $0.seenAt = kept } }
    }

    /// Lets a module's data follow something that changed, also while it's off, so that saved data keeps to the
    /// settings. Data the module can't change stays as it was.
    func follow(_ change: ModuleChange, in moduleID: String) {
        guard let request = try? request(for: moduleID),
            case .success(let data) = modules.apply(change, to: request, moduleID: moduleID), data != request.data
        else { return }
        try? keep(data, of: moduleID)
    }

    /// The same for every module that's on or has saved cards.
    func followInEveryModule(_ change: ModuleChange) {
        let on = Set(enabledModules)
        for id in AppStore.moduleIDs
        where on.contains(id) || (id == GitHubModuleID.module && !base.pullRequests.isEmpty) {
            follow(change, in: id)
        }
    }
}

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
            github: isGitHub ? base.githubInputs : nil, slot: isGitHub ? nil : slot(of: moduleID),
            state: isGitHub ? nil : run.state, memory: run.memory, isStale: run.isStale)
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
    private func savedCards(of moduleID: String) -> [BoardCard] {
        let cards = drawnCards(of: moduleID)
        return base.keepsOnlySelectedOwners ? cards.filter { isShown($0, selection: base.ownerSelection) } : cards
    }

    private var allCards: [BoardCard] { enabledModules.flatMap(cards(of:)) }

    private var dismissedItems: Set<ModuleItemKey> {
        Set(
            enabledModules.flatMap { id in
                let dismissed = id == GitHubModuleID.module ? base.dismissedIDs : run(of: id).slot.dismissedItemIDs
                return dismissed.map { ModuleItemKey(moduleID: id, itemID: $0) }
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
            id: spec.id, title: spec.title, moduleID: moduleID, emptyText: spec.emptyText,
            raisesAttention: spec.raisesAttention, cards: cards)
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
    private func card(holding id: UUID) -> BoardCard? {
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
        AppStore.moduleIDs.flatMap { id -> [(item: ModuleItemKey, title: String)] in
            let dismissed = slot(of: id).dismissedItemIDs
            guard !dismissed.isEmpty else { return [] }
            let titles = Dictionary(
                drawnCards(of: id).map { ($0.card.id, $0.card.title) }, uniquingKeysWith: { first, _ in first })
            return dismissed.map { (ModuleItemKey(moduleID: id, itemID: $0), titles[$0] ?? $0) }
        }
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

// MARK: Settings

/// A module that's turned on in Settings → Modules, other than GitHub, whose settings are made by hand.
struct OptionalModule: Identifiable {
    var id: String
    var name: String
    var manifest: ModuleManifest
}

extension AppStore {
    /// Every module but GitHub, on or off, in the board's order. One the host refused isn't listed.
    var optionalModules: [OptionalModule] {
        AppStore.moduleIDs.compactMap { id in
            guard id != GitHubModuleID.module, let manifest = manifest(of: id) else { return nil }
            return OptionalModule(id: id, name: name(of: id), manifest: manifest)
        }
    }

    func isModuleOn(_ moduleID: String) -> Bool {
        if moduleID == GitHubModuleID.module { return base.githubEnabled }
        return base.moduleInstances.contains { $0.moduleID == moduleID && $0.isEnabled }
    }

    /// Turns a module on or off. Turning it off stops its refresh and keeps its settings.
    func setModule(_ moduleID: String, on: Bool) {
        guard moduleID != GitHubModuleID.module else { return setGitHubEnabled(on) }
        guard on != isModuleOn(moduleID) else { return }
        updateInstance(of: moduleID) { $0.isEnabled = on }
        let run = run(of: moduleID)
        run.message = nil
        // Cards from before it was off may no longer be right.
        run.isStale = true
        run.isRefreshing = false
        changed()
        if on {
            runOwned { await $0.refreshNow(moduleID) }
        } else {
            let (host, instanceID) = (modules, run.instanceID)
            Task { await host.cancel(moduleID: moduleID, instanceID: instanceID) }
        }
        onModuleWindowsChange?()
    }

    /// A setting the module declares, as it's saved or at its default.
    func moduleSetting(_ settingID: String, of moduleID: String) -> JSONValue {
        setting(settingID, of: moduleID)?.value(in: slot(of: moduleID).configuration) ?? .null
    }

    /// Saves a setting the module declares and refreshes the module. A value the setting can't hold changes nothing.
    func setModuleSetting(_ settingID: String, of moduleID: String, to value: JSONValue) {
        guard moduleID != GitHubModuleID.module, let value = setting(settingID, of: moduleID)?.accepted(value),
            value != moduleSetting(settingID, of: moduleID)
        else { return }
        updateInstance(of: moduleID) {
            var saved: [String: JSONValue] = if case .object(let object) = $0.configuration { object } else { [:] }
            saved[settingID] = value
            $0.configuration = .object(saved)
        }
        // A module that's off runs nothing; its refresh once it's on reads the setting.
        if isModuleOn(moduleID) { follow(.configuration, in: moduleID) }
        changed()
        runOwned { await $0.refreshNow(moduleID) }
    }

    private func setting(_ settingID: String, of moduleID: String) -> ModuleSettingSpec? {
        manifest(of: moduleID)?.settings.first { $0.id == settingID }
    }

    /// Changes the module's saved instance, adding one that's off the first time.
    private func updateInstance(of moduleID: String, _ change: (inout ModuleInstanceState) -> Void) {
        if !base.moduleInstances.contains(where: { $0.moduleID == moduleID }) {
            base.moduleInstances.append(.init(moduleID: moduleID))
        }
        for index in base.moduleInstances.indices where base.moduleInstances[index].moduleID == moduleID {
            change(&base.moduleInstances[index])
        }
    }
}

// MARK: Windows

extension AppStore {
    /// True while the module is on and shows in a window of its own instead of on the board.
    func isInWindow(_ moduleID: String) -> Bool {
        isModuleOn(moduleID) && base.moduleWindows[moduleID]?.isOpen == true
    }

    /// Moves the module's sections from the board to a window of its own, or brings that window forward.
    func openModuleWindow(_ moduleID: String) {
        guard isModuleOn(moduleID) else { return }
        if !isInWindow(moduleID) {
            base.moduleWindows[moduleID, default: ModuleWindow()].isOpen = true
            changed()
            onModuleWindowsChange?()
        }
        onShowModule?(moduleID)
    }

    /// Puts the module's sections back on the board. Closing the window does the same.
    func closeModuleWindow(_ moduleID: String) {
        guard !isTerminating, isInWindow(moduleID) else { return }
        base.moduleWindows[moduleID]?.isOpen = false
        changed()
        onModuleWindowsChange?()
    }

    func toggleModuleAlwaysOnTop(_ moduleID: String) {
        base.moduleWindows[moduleID]?.isAlwaysOnTop.toggle()
        changed()
        onModuleWindowsChange?()
    }

    /// The module whose own window shows the note under one of its cards.
    func moduleWindow(holding id: UUID) -> String? {
        card(holding: id).map(\.moduleID).flatMap { isInWindow($0) ? $0 : nil }
    }

    /// One line on a module in its own window, for the place it left on the board, and whether it needs attention.
    func windowSummary(of moduleID: String) -> (text: String, needsAttention: Bool) {
        let sections = boardRows(inWindowOf: moduleID).compactMap { row -> BoardCardSection? in
            if case .cards(let section) = row { section } else { nil }
        }
        let needsAttention = sections.contains { $0.raisesAttention && !$0.cards.isEmpty }
        guard sections.count == 1, let section = sections.first else {
            return (sections.map { "\($0.title) \($0.cards.count)" }.joined(separator: " · "), needsAttention)
        }
        let cards = section.cards.prefix(2).map { $0.card.summary ?? $0.card.title }
        return (cards.isEmpty ? section.emptyText ?? "" : cards.joined(separator: " · "), needsAttention)
    }
}

// MARK: Refreshes

/// Why modules refresh: someone asked, the timer woke, or Stow came forward.
enum RefreshReason { case asked, timer, activation }

/// A module that reads as another account than the profile uses.
struct AccountMismatch: Identifiable {
    /// The module's ID.
    var id: String
    var source: String
    var actual: String
    var expected: String?
}

extension AppStore {
    /// What the modules on the board, or the one in its own window, say about their last refresh. All but GitHub's
    /// start with the module's name.
    func moduleMessages(inWindowOf moduleID: String? = nil) -> [String] {
        (moduleID.map { [$0] } ?? enabledModules.filter { !isInWindow($0) }).compactMap { id in
            run(of: id).message.map { id == GitHubModuleID.module ? $0 : "\(name(of: id)): \($0)" }
        }
    }

    /// True while a module that's on refreshes.
    var isRefreshing: Bool { enabledModules.contains { run(of: $0).isRefreshing } }

    var accountMismatches: [AccountMismatch] {
        enabledModules.compactMap { id in
            run(of: id).mismatch.map {
                AccountMismatch(
                    id: id, source: name(of: id), actual: $0.account, expected: slot(of: id).identity?.account)
            }
        }
    }

    /// The refresh button and ⌘R: GitHub and every other module that's on.
    func refreshBoard() async {
        async let github: Void = refresh()
        await refreshModules()
        await github
    }

    /// Refreshes one module now, if it's on.
    func refreshNow(_ moduleID: String) async {
        guard moduleID != GitHubModuleID.module else { return await refresh() }
        guard !isRestoringBackup, !isPaused, !isStopped else { return }
        await refreshModule(moduleID)
    }

    /// Refreshes the modules that are on and due, side by side, other than GitHub, which has its own schedule.
    func refreshModules(_ reason: RefreshReason = .asked) async {
        await withTaskGroup(of: Void.self) { group in
            for id in enabledModules where id != GitHubModuleID.module && isDue(id, for: reason) {
                group.addTask { await self.refreshNow(id) }
            }
        }
    }

    private func isDue(_ moduleID: String, for reason: RefreshReason) -> Bool {
        guard let policy = manifest(of: moduleID)?.refresh else { return false }
        return switch reason {
        case .asked: true
        case .timer: !wasAsked(moduleID, within: policy.intervalSeconds)
        case .activation: policy.onActivation && !wasAsked(moduleID, within: 60)
        }
    }

    /// True when a refresh that didn't fail began less than `seconds` ago.
    func wasAsked(_ moduleID: String, within seconds: Int) -> Bool {
        run(of: moduleID).lastAttempt.map { now() < $0 + .seconds(seconds) } ?? false
    }

    /// Refreshes a module that's on and keeps what it brings. False when the refresh failed.
    @discardableResult func refreshModule(_ moduleID: String) async -> Bool {
        guard enabledModules.contains(moduleID) else { return true }
        let run = run(of: moduleID)
        let attempt = now()
        run.lastAttempt = attempt
        let succeeded = await ask(moduleID)
        // A refresh that failed is due again at once, unless a later attempt has started since.
        if !succeeded, run.lastAttempt == attempt { run.lastAttempt = nil }
        return succeeded
    }

    private func ask(_ moduleID: String) async -> Bool {
        let run = run(of: moduleID)
        let generation = sessionGeneration
        defer { if generation == sessionGeneration { run.isRefreshing = false } }
        while true {
            run.isRefreshing = true
            moduleRevision += 1
            guard let asked = try? request(for: moduleID, revision: moduleRevision) else { return false }
            let answer = await modules.refresh(asked, moduleID: moduleID, enabled: true)
            // One that ended after the account, the program or the profile's data changed brings nothing.
            let isCurrent = generation == sessionGeneration && enabledModules.contains(moduleID)
            let revision = answer.request.revision
            // Keeping cards that began from older data could bring back what a newer refresh replaced.
            let isOutdated = revision <= run.kept.newestRequest && revision != run.kept.revision
            let succeeded = isOutdated || settle(answer, of: moduleID, isCurrent: isCurrent)
            // The next request is made from what was just kept.
            guard isCurrent, !Task.isCancelled, answer.needsFollowup || isOutdated else { return succeeded }
        }
    }

    /// Keeps what a refresh brought, once for all its callers, or says why it failed. False when it failed.
    private func settle(_ answer: ModuleAnswer, of moduleID: String, isCurrent: Bool) -> Bool {
        let run = run(of: moduleID)
        switch answer.outcome {
        case .success(let result):
            guard isCurrent, run.kept.revision != answer.request.revision else { return true }
            do { try commit(result, of: moduleID, asked: answer.request) } catch {
                failRefresh(of: moduleID, message: ModuleFailure.invalidResult("").message)
                return false
            }
            run.kept = (answer.request.revision, moduleRevision)
            return true
        // A newer refresh applies its own result.
        case .failure(.staleRevision): return true
        case .failure(.identityMismatch(let identity)):
            // A refresh that asked for an older login can name the one this profile now uses; that is no mismatch.
            guard isCurrent, slot(of: moduleID).identity?.matches(identity) != true else { return false }
            // The module pauses: its cards stay, shown as not refreshed, and no details are fetched.
            run.mismatch = identity
            failRefresh(of: moduleID, message: nil)
            cancelDetails()
            return false
        case .failure(let failure):
            if isCurrent { failRefresh(of: moduleID, message: failure.message) }
            return false
        }
    }

    private func failRefresh(of moduleID: String, message: String?) {
        let run = run(of: moduleID)
        run.isStale = true
        run.message = message
    }

    private func commit(_ result: ModuleRefreshResult, of moduleID: String, asked: ModuleRequest) throws {
        let run = run(of: moduleID)
        try keep(result.data, of: moduleID)
        run.mismatch = nil
        run.isStale = false
        updateSlot(of: moduleID) {
            $0.identity = result.identity ?? $0.identity
            $0.lastRefreshAt = result.refreshedAt
        }
        // The new data follows what changed while the refresh ran.
        let slot = slot(of: moduleID)
        if slot.configuration != asked.configuration { follow(.configuration, in: moduleID) }
        if slot.facetSelections != asked.facetSelections { follow(.facetSelections, in: moduleID) }
        if slot.pins != asked.pins { follow(.pins, in: moduleID) }
        run.details = run.details.filter { $0.value.revision >= result.revision }
        if !run.details.isEmpty { follow(.details(run.details.mapValues(\.value)), in: moduleID) }
        // Cards that show for the first time start as seen.
        let unseen = savedCards(of: moduleID).filter { slot.seenAt[$0.card.id] == nil }
        if !unseen.isEmpty {
            updateSlot(of: moduleID) { for card in unseen { $0.seenAt[card.card.id] = result.refreshedAt } }
        }
        run.isRefreshing = false
        let incomplete = "Some \(name(of: moduleID)) data is incomplete. Cached cards are retained."
        run.message = result.warning ?? (result.isComplete ? nil : incomplete)
        changed()
    }

    /// Adopts the account the module reads as. Its cards belong to the old account and go; pins and notes stay.
    func useCurrentAccount(of moduleID: String) async {
        let run = run(of: moduleID)
        guard let actual = run.mismatch else { return }
        run.mismatch = nil
        updateSlot(of: moduleID) {
            $0.identity = actual
            $0.dismissedItemIDs = []
            $0.seenAt = [:]
        }
        run.forget()
        try? keep(ModuleData(), of: moduleID)
        expandedItems = expandedItems.filter { $0.moduleID != moduleID }
        cancelDetails()
        sessionGeneration += 1
        restartModules()
        changed()
        await refreshNow(moduleID)
    }

    /// Cancels the refreshes in flight and starts a new host, so the next refresh never joins one that asked with
    /// the old login or program, whose answer would otherwise come back under the new one.
    func restartModules() {
        cancelModuleRefreshes()
        modules = makeModules()
    }

    func cancelModuleRefreshes() {
        let host = modules
        for (id, run) in moduleRuns {
            run.isRefreshing = false
            let instanceID = run.instanceID
            Task { await host.cancel(moduleID: id, instanceID: instanceID) }
        }
    }
}

// MARK: Items

extension AppStore {
    /// Opens or closes a card's details. Opening it counts as seeing what others added, and fetches fresh details.
    func toggleDetails(_ item: ModuleItemKey) {
        if expandedItems.remove(item) != nil {
            detailTasks.removeValue(forKey: item)?.cancel()
            detailTokens[item] = nil
            loadingDetails.remove(item)
            return
        }
        expandedItems.insert(item)
        markSeen(item)
        let run = run(of: item.moduleID)
        guard !isDemo, enabledModules.contains(item.moduleID), manifest(of: item.moduleID)?.hasDetails == true,
            canAsk(item.moduleID), run.mismatch == nil,
            !loadingDetails.contains(item), let request = try? request(for: item.moduleID)
        else { return }
        loadingDetails.insert(item)
        let generation = sessionGeneration
        let token = UUID()
        detailTokens[item] = token
        let host = modules
        detailTasks[item] = Task {
            defer {
                if detailTokens[item] == token {
                    loadingDetails.remove(item)
                    detailTasks[item] = nil
                    detailTokens[item] = nil
                }
            }
            let outcome = await host.details(
                ModuleDetailsRequest(
                    instanceID: request.instanceID, itemID: item.itemID, configuration: request.configuration,
                    data: request.data), moduleID: item.moduleID)
            guard !Task.isCancelled, detailTokens[item] == token, generation == sessionGeneration,
                enabledModules.contains(item.moduleID)
            else { return }
            switch outcome {
            case .success(let value):
                run.details[item.itemID] = (value, moduleRevision)
                follow(.details([item.itemID: value]), in: item.moduleID)
                changed()
            case .failure(.cancelled): return
            case .failure: run.message = "Details are unavailable. The cached card is still available."
            }
        }
    }

    /// Marks what others added to a saved card as seen now.
    func markSeen(_ item: ModuleItemKey) {
        guard savedCards(of: item.moduleID).contains(where: { $0.id == item }) else { return }
        updateSlot(of: item.moduleID) { $0.seenAt[item.itemID] = .now }
        changed()
    }

    /// Opens the card's page, which counts as seeing what others added.
    func openCard(_ card: BoardCard) {
        guard let url = card.card.link.flatMap(URL.init(string:)) else { return }
        markSeen(card.id)
        AppStore.openLink(url)
    }

    /// What a card's badge shows, counting what others added since the card was last seen.
    func badge(for card: BoardCard) -> BadgeSummary? {
        let seenAt =
            card.moduleID == GitHubModuleID.module ? base.reviewSeenAt : run(of: card.moduleID).slot.seenAt
        return card.card.badge?.summary(seenAt: seenAt[card.card.id])
    }

    func pin(_ pin: ModulePin, in moduleID: String) {
        updateSlot(of: moduleID) {
            if !$0.isPinned(pin.itemID) { $0.pins.append(pin) }
            $0.dismissedItemIDs.removeAll { $0 == pin.itemID }
        }
        follow(.pins, in: moduleID)
        changed()
        runOwned { await $0.refreshNow(moduleID) }
    }

    func togglePin(_ card: BoardCard) {
        guard slot(of: card.moduleID).isPinned(card.card.id) else {
            pin(ModulePin(itemID: card.card.id, data: card.card.pinData), in: card.moduleID)
            return
        }
        updateSlot(of: card.moduleID) { $0.pins.removeAll { $0.itemID == card.card.id } }
        follow(.pins, in: card.moduleID)
        changed()
    }

    func dismiss(_ item: ModuleItemKey) {
        updateSlot(of: item.moduleID) {
            if !$0.dismissedItemIDs.contains(item.itemID) { $0.dismissedItemIDs.append(item.itemID) }
        }
        changed()
    }

    func restoreDismissal(_ item: ModuleItemKey) {
        updateSlot(of: item.moduleID) { $0.dismissedItemIDs.removeAll { $0 == item.itemID } }
        changed()
    }

    /// Adds a note linked to the card's item.
    func addNote(to card: BoardCard) {
        if card.moduleID == GitHubModuleID.module, let reference = PullRequestReference(pin: card.pin) {
            addNote(reference: reference)
        } else {
            let link = ModuleItemLink(moduleID: card.moduleID, itemID: card.card.id, title: card.card.title)
            addNote(link: .moduleItem(link))
        }
    }
}
