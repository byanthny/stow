import Foundation
import StowCore
import StowExtensionSDK
import StowSampleExtension

extension AppStore {
    func sampleEnabled(noteID: UUID? = nil) -> Bool {
        base.extensionInstances.contains { $0.moduleID == sampleID && $0.noteID == noteID && $0.isEnabled }
    }

    func toggleSample(noteID: UUID? = nil) {
        if let index = base.extensionInstances.firstIndex(where: { $0.moduleID == sampleID && $0.noteID == noteID }) {
            base.extensionInstances[index].isEnabled.toggle()
            let instance = base.extensionInstances[index]
            if !instance.isEnabled {
                accessoryRuns.removeValue(forKey: instance.id)?.cancel()
                accessoryTokens[instance.id] = nil
                accessoryResults[instance.id] = nil
                Task { await accessoryHost.cancel(instanceID: instance.id, moduleID: instance.moduleID) }
            }
        } else {
            base.extensionInstances.append(
                .init(
                    moduleID: sampleID, slot: noteID == nil ? .boardAccessory : .noteAccessory,
                    noteID: noteID, isEnabled: true))
        }
        changed()
        runOwned { await $0.refreshAccessories() }
    }

    func refreshAccessories() async {
        guard !isRestoringBackup, !isPaused else { return }
        // A refresh that began while the store ran ends once it stops, so a closing profile starts no more
        // accessories. One asked of an already stopped store still runs: tests that silence a store's timers by
        // stopping it, then refresh its accessories by hand.
        let beganRunning = !isStopped
        for id in base.extensionInstances.map(\.id) {
            guard !Task.isCancelled, !isRestoringBackup, !isPaused, !(beganRunning && isStopped) else { return }
            guard let instance = base.extensionInstances.first(where: { $0.id == id && $0.isEnabled }) else {
                continue
            }
            if let existing = accessoryRuns[id] {
                await existing.value
                continue
            }
            let token = UUID()
            accessoryTokens[id] = token
            let task = Task { [weak self] in
                guard let self, !Task.isCancelled,
                    base.extensionInstances.contains(where: { $0.id == id && $0.isEnabled })
                else { return }
                defer {
                    if accessoryTokens[id] == token {
                        accessoryRuns[id] = nil
                        accessoryTokens[id] = nil
                    }
                }
                let request = AccessoryRequest(
                    instanceID: id, slot: instance.slot,
                    configurationVersion: instance.configurationVersion, configuration: instance.configuration)
                let result = await accessoryHost.run(request, moduleID: instance.moduleID, enabled: true)
                guard !Task.isCancelled,
                    base.extensionInstances.contains(where: { $0.id == id && $0.isEnabled })
                else { return }
                if accessoryResults[id] != result { accessoryResults[id] = result }
            }
            accessoryRuns[id] = task
            await task.value
        }
    }

    /// The sample module's instance in this profile, if it was ever turned on.
    private var sampleCardsInstance: ModuleInstanceState? {
        base.moduleInstances.first { $0.moduleID == SyntheticModule.id }
    }

    /// Settings → Accessories → Sample cards.
    var sampleCardsEnabled: Bool { sampleCardsInstance?.isEnabled == true }

    var sampleCardCount: Int { SyntheticModule.itemCount(in: sampleCardsInstance?.configuration ?? .object([:])) }

    func setSampleCards(enabled: Bool) {
        if let index = base.moduleInstances.firstIndex(where: { $0.moduleID == SyntheticModule.id }) {
            base.moduleInstances[index].isEnabled = enabled
        } else {
            base.moduleInstances.append(.init(moduleID: SyntheticModule.id, isEnabled: enabled))
        }
        if !enabled { moduleCards[SyntheticModule.id] = nil }
        changed()
        runOwned { await $0.refreshModules() }
    }

    func setSampleCardCount(_ count: Int) {
        guard let index = base.moduleInstances.firstIndex(where: { $0.moduleID == SyntheticModule.id }) else { return }
        base.moduleInstances[index].configuration = .object(["itemCount": .number(Double(count))])
        changed()
        runOwned { await $0.refreshModules() }
    }

    /// Refreshes each module that's on. One that's off never runs and shows no cards.
    func refreshModules() async {
        guard !isRestoringBackup, !isPaused else { return }
        for instance in base.moduleInstances {
            guard instance.isEnabled else {
                moduleCards[instance.moduleID] = nil
                continue
            }
            moduleRevision += 1
            let request = ModuleRequest(
                instanceID: instance.id, revision: moduleRevision, configuration: instance.configuration)
            let outcome = await modules.refresh(request, moduleID: instance.moduleID, enabled: true)
            // A module turned off or changed while it ran keeps the newer setting's cards.
            guard let current = base.moduleInstances.first(where: { $0.id == instance.id }), current.isEnabled,
                current.configuration == instance.configuration
            else { continue }
            if case .success(let result) = outcome { moduleCards[instance.moduleID] = result.board.cards }
        }
    }

    /// Each enabled module's sections with their cards, in the module's order.
    var moduleSections: [ModuleSectionCards] {
        base.moduleInstances.filter(\.isEnabled).flatMap { instance -> [ModuleSectionCards] in
            guard let manifest = modules.registry.manifests[instance.moduleID],
                let cards = moduleCards[instance.moduleID]
            else { return [] }
            return manifest.sections.map { spec in
                ModuleSectionCards(spec: spec, cards: cards.filter { $0.sectionID == spec.id })
            }
        }
    }
}

/// A module's section and the cards in it.
struct ModuleSectionCards: Identifiable {
    var spec: ModuleSectionSpec
    var cards: [ModuleCard]
    var id: String { spec.id }
}
