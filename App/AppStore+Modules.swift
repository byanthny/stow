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
    /// True while the last refresh kept couldn't read everything.
    var isIncomplete = false
    /// When the last refresh that didn't fail began.
    @ObservationIgnored var lastAttempt: ContinuousClock.Instant?
    /// The last refresh kept, and the newest request made by then. Any other request up to it began from older data.
    @ObservationIgnored var kept: (revision: UInt64, newestRequest: UInt64) = (0, 0)
    /// What the board says about the last refresh, when there is something to say.
    var message: String?
    /// The account the module reads as while it differs from the one this profile uses. Cleared when it reads as the
    /// profile's account again, or when the person chooses to use the current account here.
    var mismatch: ModuleIdentity?
    /// The cards last drawn, and what they were drawn from.
    @ObservationIgnored var drawn: (inputs: ModuleInputs, cards: [BoardCard])?
    /// Details fetched this session, with the newest refresh asked for by then.
    @ObservationIgnored var details: [String: (value: JSONValue, revision: UInt64)] = [:]

    init(isStale: Bool = true) { self.isStale = isStale }

    /// Forgets everything held in memory, as when the saved data is replaced.
    func forget() {
        memory = .object([:])
        isStale = true
        isIncomplete = false
        drawn = nil
        details = [:]
    }
}

extension ModuleSlot {
    /// Only what a module's cards can show.
    var drawn: ModuleSlot {
        ModuleSlot(configuration: configuration, pins: pins, facetSelections: facetSelections, identity: identity)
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
    var enabledModules: [String] { moduleIDs.filter(isModuleOn) }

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

    /// What the host holds for the module.
    func slot(of moduleID: String) -> ModuleSlot { base.slot(of: moduleID) }

    func updateSlot(of moduleID: String, _ change: (inout ModuleSlot) -> Void) {
        var slot = slot(of: moduleID)
        change(&slot)
        base.setSlot(slot, of: moduleID)
    }

    func request(for moduleID: String, revision: UInt64 = 0) throws -> ModuleRequest {
        let run = run(of: moduleID)
        let slot = slot(of: moduleID)
        return ModuleRequest(
            instanceID: run.instanceID, revision: revision, configuration: slot.configuration,
            data: ModuleData(state: try base.moduleState(of: moduleID), memory: run.memory),
            pins: slot.pins, facetSelections: slot.facetSelections, expectedIdentity: slot.identity,
            isStale: run.isStale)
    }

    /// Keeps a module's new data, and drops the seen dates of cards that aren't saved any more.
    func keep(_ data: ModuleData, of moduleID: String) throws {
        let run = run(of: moduleID)
        try base.setModuleState(data.state, of: moduleID)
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
        for id in moduleIDs
        where on.contains(id) || (id == GitHubModuleID.module && !base.pullRequests.isEmpty) {
            follow(change, in: id)
        }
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
        moduleIDs.compactMap { id in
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
