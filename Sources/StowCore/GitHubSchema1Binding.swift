import Foundation
import StowExtensionSDK

/// A module's data as the host holds it: saved state, pins, dismissals, the account it reads as, and when it last
/// refreshed.
public struct ModuleSlot: Equatable, Sendable {
    public var state: ModuleState
    public var pins: [ModulePin]
    public var dismissedItemIDs: [String]
    public var identity: ModuleIdentity?
    public var lastRefreshAt: Date?

    public init(
        state: ModuleState = .init(), pins: [ModulePin] = [], dismissedItemIDs: [String] = [],
        identity: ModuleIdentity? = nil, lastRefreshAt: Date? = nil
    ) {
        self.state = state
        self.pins = pins
        self.dismissedItemIDs = dismissedItemIDs
        self.identity = identity
        self.lastRefreshAt = lastRefreshAt
    }
}

/// Maps GitHub's keys in a schema 1 state file into the module's slot and back, so older versions keep reading the
/// file they wrote.
public enum GitHubSchema1Binding {
    public static func slot(from state: AppState) throws -> ModuleSlot {
        ModuleSlot(
            state: try GitHubModuleState(pullRequests: state.pullRequests).moduleState,
            pins: try state.pins.map { try $0.modulePin }, dismissedItemIDs: state.dismissedIDs,
            identity: state.viewerLogin.map(ModuleIdentity.init), lastRefreshAt: state.lastRefreshAt)
    }

    /// Writes the slot back into the schema 1 keys. A pin without its reference can't be written there and is left
    /// out.
    public static func apply(_ slot: ModuleSlot, to state: inout AppState) throws {
        state.pullRequests = try GitHubModuleState(slot.state).pullRequests
        state.pins = slot.pins.compactMap(PullRequestReference.init(pin:))
        state.dismissedIDs = slot.dismissedItemIDs
        state.viewerLogin = slot.identity?.account
        state.lastRefreshAt = slot.lastRefreshAt
    }
}
