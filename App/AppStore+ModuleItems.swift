import Foundation
import Observation
import StowCore
import StowExtensionSDK
import StowExtensions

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
                    data: request.data, expectedIdentity: request.expectedIdentity), moduleID: item.moduleID)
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
        card.card.badge?.summary(seenAt: base.seenAt(card.card.id, of: card.moduleID))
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
