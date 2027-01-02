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
}

/// Maps the saved GitHub keys to the module's slot and state and back, so state files keep the shape other versions
/// read.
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
