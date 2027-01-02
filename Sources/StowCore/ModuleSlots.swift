import Foundation
import StowExtensionSDK

/// What the host holds for a module besides the module's own data.
public struct ModuleSlot: Equatable, Sendable {
    public var configuration: JSONValue
    public var pins: [ModulePin]
    public var dismissedItemIDs: [String]
    public var facetSelections: [String: [String]]
    /// When each card's additions were last seen, by item ID.
    public var seenAt: [String: Date]
    public var identity: ModuleIdentity?
    public var lastRefreshAt: Date?

    public init(
        configuration: JSONValue = .object([:]), pins: [ModulePin] = [], dismissedItemIDs: [String] = [],
        facetSelections: [String: [String]] = [:], seenAt: [String: Date] = [:], identity: ModuleIdentity? = nil,
        lastRefreshAt: Date? = nil
    ) {
        self.configuration = configuration
        self.pins = pins
        self.dismissedItemIDs = dismissedItemIDs
        self.facetSelections = facetSelections
        self.seenAt = seenAt
        self.identity = identity
        self.lastRefreshAt = lastRefreshAt
    }

    public func isPinned(_ itemID: String) -> Bool { pins.contains { $0.itemID == itemID } }

    /// Moves what the slot holds about items to their new IDs. A dismissal doesn't move onto an item that was already
    /// known by its new ID.
    public mutating func move(_ items: [String: ModulePin], knownItemIDs: Set<String>) {
        guard !items.isEmpty else { return }
        var ids = Set<String>()
        pins = pins.map { items[$0.itemID] ?? $0 }.filter { ids.insert($0.itemID).inserted }
        ids = []
        dismissedItemIDs = dismissedItemIDs.compactMap { old in
            guard let new = items[old]?.itemID else { return old }
            return knownItemIDs.contains(new) ? nil : new
        }.filter { ids.insert($0).inserted }
        for (old, new) in items {
            guard let date = seenAt.removeValue(forKey: old) else { continue }
            seenAt[new.itemID] = max(seenAt[new.itemID] ?? date, date)
        }
    }
}

/// What the state saves for a module, by its ID.
extension AppState {
    public func slot(of moduleID: String) -> ModuleSlot {
        if moduleID == GitHubModuleID.module { return githubSlot }
        var slot = otherModules[moduleID]?.slot ?? ModuleSlot()
        slot.configuration = moduleInstances.first { $0.moduleID == moduleID }?.configuration ?? slot.configuration
        return slot
    }

    /// Leaves the configuration, which the settings write.
    public mutating func setSlot(_ slot: ModuleSlot, of moduleID: String) {
        if moduleID == GitHubModuleID.module { return githubSlot = slot }
        var slot = slot
        slot.configuration = ModuleSlot().configuration
        otherModules[moduleID, default: .init()].slot = slot
    }

    public func moduleState(of moduleID: String) throws -> ModuleState {
        moduleID == GitHubModuleID.module ? try githubState() : otherModules[moduleID]?.state ?? ModuleState()
    }

    public mutating func setModuleState(_ state: ModuleState, of moduleID: String) throws {
        if moduleID == GitHubModuleID.module { return try setGitHubState(state) }
        otherModules[moduleID, default: .init()].state = state
    }

    public func dismissedItemIDs(of moduleID: String) -> [String] {
        moduleID == GitHubModuleID.module ? dismissedIDs : otherModules[moduleID]?.slot.dismissedItemIDs ?? []
    }

    /// When the card's additions were last seen.
    public func seenAt(_ itemID: String, of moduleID: String) -> Date? {
        moduleID == GitHubModuleID.module ? reviewSeenAt[itemID] : otherModules[moduleID]?.slot.seenAt[itemID]
    }
}

/// Maps GitHub's values in the app state to the module's slot and state and back.
extension AppState {
    /// The saved values GitHub's board is drawn from, to tell when to draw it again.
    public struct GitHubInputs: Equatable, Sendable {
        var pullRequests: [PullRequestSnapshot]
        var pins: [PullRequestReference]
        var viewerLogin: String?
        var selection: OwnerSelection
        var configuration: GitHubModuleConfiguration
    }

    public var githubInputs: GitHubInputs {
        GitHubInputs(
            pullRequests: pullRequests, pins: pins, viewerLogin: viewerLogin, selection: ownerSelection,
            configuration: githubConfiguration)
    }

    private var githubConfiguration: GitHubModuleConfiguration {
        GitHubModuleConfiguration(
            keepsReviewed: keepsReviewedPullRequests, keepTime: terminalCardKeepTime,
            keepsOnlySelectedOwners: keepsOnlySelectedOwners)
    }

    /// Setting it leaves the configuration, which the settings write. A pin without its pull request can't be saved
    /// and is left out.
    public var githubSlot: ModuleSlot {
        get {
            ModuleSlot(
                configuration: githubConfiguration.json, pins: pins.map(\.modulePin), dismissedItemIDs: dismissedIDs,
                facetSelections: [BoardFacet.owner: ownerSelection.owners], seenAt: reviewSeenAt,
                identity: viewerLogin.map(ModuleIdentity.init), lastRefreshAt: lastRefreshAt)
        }
        set {
            pins = newValue.pins.compactMap(PullRequestReference.init(pin:))
            dismissedIDs = newValue.dismissedItemIDs
            ownerSelection = OwnerSelection(newValue.facetSelections[BoardFacet.owner] ?? [])
            reviewSeenAt = newValue.seenAt
            viewerLogin = newValue.identity?.account
            lastRefreshAt = newValue.lastRefreshAt
        }
    }

    public func githubState() throws -> ModuleState { try GitHubModuleState(pullRequests: pullRequests).moduleState }

    public mutating func setGitHubState(_ state: ModuleState) throws {
        pullRequests = try GitHubModuleState(state).pullRequests
    }
}
