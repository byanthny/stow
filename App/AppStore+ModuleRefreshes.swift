import Foundation
import Observation
import StowCore
import StowExtensionSDK
import StowExtensions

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
        // What `keep` draws is the confirmed board.
        let wasStale = run.isStale
        run.isStale = false
        let wasSlot = self.slot(of: moduleID)
        if !result.movedItems.isEmpty {
            let known = Set(savedCards(of: moduleID).map(\.card.id))
            updateSlot(of: moduleID) { $0.move(result.movedItems, knownItemIDs: known) }
        }
        do { try keep(result.data, of: moduleID) } catch {
            run.isStale = wasStale
            base.setSlot(wasSlot, of: moduleID)
            throw error
        }
        if !result.movedItems.isEmpty {
            for note in notes where note.link != nil {
                note.link = note.link?.following(result.movedItems, in: moduleID)
            }
        }
        run.mismatch = nil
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
        run.isIncomplete = !result.isComplete
        let incomplete = "Some \(name(of: moduleID)) data didn’t load. The last saved cards still show."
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

    /// Cancels the refreshes in flight and starts a new host.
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
