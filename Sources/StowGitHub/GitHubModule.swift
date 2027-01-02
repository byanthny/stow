import Foundation
import StowCore
import StowExtensionSDK

/// GitHub as a module: pull requests from the user's `gh` login as cards, reconciled with what the profile saved.
public struct GitHubModule: StowModule {
    public let descriptor = AccessoryDescriptor.module(id: GitHubModuleID.module, name: "GitHub")
    public let manifest = ModuleManifest(
        stateVersion: GitHubModuleState.version, enableTitle: "Show pull requests",
        summary: "Your pull requests and review requests, read with your GitHub CLI login.",
        symbol: "arrow.triangle.pull", itemNoun: "pull request",
        refresh: RefreshPolicy(intervalSeconds: 120, timeoutSeconds: 300, onActivation: true),
        sections: [
            ModuleSectionSpec(
                id: GitHubModuleID.needsYou, title: "Needs you", emptyText: "Nothing needs you right now.",
                raisesAttention: true),
            ModuleSectionSpec(id: GitHubModuleID.waiting, title: "Waiting", emptyText: "No pull requests waiting."),
            ModuleSectionSpec(id: GitHubModuleID.merged, title: "Merged"),
        ],
        facets: [
            ModuleFacetSpec(id: BoardFacet.owner, title: "Organizations", noun: "organization"),
            ModuleFacetSpec(id: BoardFacet.repository, title: "Repositories", noun: "repository"),
        ],
        settings: [
            ModuleSettingSpec(id: GitHubModuleConfiguration.Key.path.rawValue, title: "GitHub CLI", kind: .path),
            ModuleSettingSpec(
                id: GitHubModuleConfiguration.Key.keepsReviewed.rawValue, title: "Keep pull requests you’ve reviewed", kind: .toggle(default: false)),
            ModuleSettingSpec(
                id: GitHubModuleConfiguration.Key.keepTime.rawValue, title: "Keep merged and closed",
                kind: .choice(
                    options: TerminalCardKeepTime.allCases.map(\.rawValue),
                    default: TerminalCardKeepTime.default.rawValue)),
            ModuleSettingSpec(
                id: GitHubModuleConfiguration.Key.keepsOnlySelectedOwners.rawValue, title: "Keep only selected organizations on disk",
                kind: .toggle(default: false)),
        ],
        linkPatterns: [ModuleLinkPattern(host: "github.com", pathPattern: "^/[^/]+/[^/]+/pull/[0-9]+/?$")],
        reportsIdentity: true, hasDetails: true)

    private let client: (any GitHubClient)?

    /// Without a client it still draws saved cards, but can't refresh them.
    public init(client: (any GitHubClient)? = nil) { self.client = client }

    public func refresh(_ request: ModuleRequest) async throws -> ModuleRefreshResult {
        guard let client else { throw ModuleError.failed(GitHubError.unavailable.localizedDescription) }
        let configuration = GitHubModuleConfiguration(request.configuration)
        let pins = Self.pins(request)
        let known = try KnownCards(request).asLastSeen
        // Without the reviewed search, a refresh starts from none of the cards only it kept.
        let start = configuration.keepsReviewed ? known : droppingReviewedOnlyCards(known, pins: pins)
        let result: GitHubRefreshResult
        do {
            result = try await client.refresh(
                pins: pins, previous: start, expectedViewerLogin: request.expectedIdentity?.account,
                includeReviewed: configuration.keepsReviewed)
        } catch GitHubError.accountMismatch(let actual) {
            throw ModuleError.identityMismatch(ModuleIdentity(account: actual))
        } catch let error as GitHubError {
            throw ModuleError.failed(error.localizedDescription)
        }
        let currentPins = pins.map { result.moved[$0.id] ?? $0 }
        let reconciled = reconcileSnapshots(
            previous: Self.following(result, start), incoming: result.snapshots, pins: currentPins, now: result.fetchedAt,
            keepTime: configuration.keepTime)
        let cards = configuration.keepsReviewed ? reconciled : droppingReviewedOnlyCards(reconciled, pins: currentPins)
        return ModuleRefreshResult(
            revision: request.revision, data: try KnownCards(cards, keptFor: request).data,
            identity: ModuleIdentity(account: result.viewerLogin), isComplete: result.isComplete,
            warning: result.warning, refreshedAt: result.fetchedAt, movedItems: result.moved.mapValues(\.modulePin))
    }

    /// The known cards without those GitHub says are gone, and with those it moved under their new ID.
    private static func following(
        _ result: GitHubRefreshResult, _ cards: [PullRequestSnapshot]
    ) -> [PullRequestSnapshot] {
        let ids = Set(cards.map(\.id))
        return cards.compactMap { card in
            if result.goneIDs.contains(card.id) { return nil }
            guard let reference = result.moved[card.id] else { return card }
            guard !ids.contains(reference.id) else { return nil }
            var card = card
            card.reference = reference
            return card
        }
    }

    public func render(_ request: ModuleRequest) throws -> ModuleBoard {
        let pinned = Set(request.pins.map(\.itemID))
        let viewer = request.expectedIdentity?.account
        // An ID longer than the host takes can't be a pull request on GitHub, and a restored backup can name one twice.
        var ids = Set<String>()
        let cards = try KnownCards(request).asLastSeen
            .filter { $0.id.utf8.count <= 256 && ids.insert($0.id).inserted }
            .map { $0.moduleCard(isPinned: pinned.contains($0.id), viewer: viewer) }
        guard cards.count > Self.maximumCardCount else { return ModuleBoard(cards: cards) }
        func comesFirst(_ card: ModuleCard) -> Bool {
            pinned.contains(card.id) || card.sectionID == GitHubModuleID.needsYou
        }
        let ordered = cards.filter(comesFirst) + cards.filter { !comesFirst($0) }
        return ModuleBoard(cards: Array(ordered.prefix(Self.maximumCardCount)))
    }

    /// The most cards the host takes. Past it, pinned cards and those that need you stay.
    static let maximumCardCount = 1_000

    public func apply(_ change: ModuleChange, to request: ModuleRequest) throws -> ModuleData {
        let configuration = GitHubModuleConfiguration(request.configuration)
        let pins = Self.pins(request)
        let known = try KnownCards(request)
        var cards = known.all
        switch change {
        case .configuration:
            cards = droppingExpiredTerminalCards(
                cards, pins: pins, keepTime: configuration.keepTime, now: request.requestedAt)
            if !configuration.keepsReviewed { cards = droppingReviewedOnlyCards(cards, pins: pins) }
        case .pins:
            // A pin Stow hasn't fetched yet shows a card with only its name.
            let ids = Set(cards.map(\.id))
            cards += pins.filter { !ids.contains($0.id) }
                .map { PullRequestSnapshot(reference: $0, title: $0.displayName, isStale: true) }
        case .facetSelections: break
        case .details(let fetched):
            for index in cards.indices {
                guard let value = fetched[cards[index].id] else { continue }
                let details = try value.decoded(as: PullRequestDetails.self)
                if let old = cards[index].details, old.fetchedAt > details.fetchedAt { continue }
                cards[index].details = details
            }
        }
        let kept = KnownCards(cards, keptFor: request)
        return kept.saved == known.saved && kept.unsaved == known.unsaved ? request.data : try kept.data
    }

    public func details(_ request: ModuleDetailsRequest) async throws -> JSONValue {
        guard let client, let card = try KnownCards(request.data).all.first(where: { $0.id == request.itemID })
        else { throw ModuleError.failed(GitHubError.unavailable.localizedDescription) }
        do {
            return try JSONValue(
                encoding: try await client.details(
                    for: card.reference, expectedViewerLogin: request.expectedIdentity?.account))
        } catch GitHubError.accountMismatch(let actual) {
            throw ModuleError.identityMismatch(ModuleIdentity(account: actual))
        } catch let error as GitHubError {
            throw ModuleError.failed(error.localizedDescription)
        }
    }

    private static func pins(_ request: ModuleRequest) -> [PullRequestReference] {
        request.pins.compactMap(PullRequestReference.init(pin:))
    }
}

/// Every card the profile knows: the saved ones, and other owners' while the profile saves only its selected owners'.
private struct KnownCards {
    var saved: [PullRequestSnapshot]
    var unsaved: [PullRequestSnapshot] = []
    private var isStale = false

    init(_ data: ModuleData) throws {
        saved = try GitHubModuleState(data.state).pullRequests
        unsaved = try GitHubModuleState(ModuleState(data: data.memory)).pullRequests
    }

    init(_ request: ModuleRequest) throws {
        try self.init(request.data)
        isStale = request.isStale
    }

    /// Splits the cards by what the request's settings, selection and pins let the profile save.
    init(_ cards: [PullRequestSnapshot], keptFor request: ModuleRequest) {
        let selection = OwnerSelection(request.facetSelections[BoardFacet.owner] ?? [])
        guard GitHubModuleConfiguration(request.configuration).keepsOnlySelectedOwners, !selection.isAll else {
            saved = cards
            return
        }
        let pinned = Set(request.pins.map(\.itemID))
        func isSaved(_ card: PullRequestSnapshot) -> Bool {
            selection.contains(card.reference.owner) || pinned.contains(card.id)
        }
        saved = cards.filter(isSaved)
        unsaved = cards.filter { !isSaved($0) }
    }

    var all: [PullRequestSnapshot] { saved + unsaved }

    /// Until a refresh confirms them, no card says that it's ready.
    var asLastSeen: [PullRequestSnapshot] {
        guard isStale else { return all }
        return all.map { card in
            var card = card
            card.markStale()
            card.readinessIsComplete = false
            return card
        }
    }

    var data: ModuleData {
        get throws {
            ModuleData(
                state: try GitHubModuleState(pullRequests: saved).moduleState,
                memory: unsaved.isEmpty ? .object([:]) : try GitHubModuleState(pullRequests: unsaved).moduleState.data)
        }
    }
}
