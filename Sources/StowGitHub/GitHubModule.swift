import Foundation
import StowCore
import StowExtensionSDK

/// GitHub as a module: pull requests from the user's `gh` login as cards, reconciled with what the profile saved.
public struct GitHubModule: StowModule {
    public let descriptor = AccessoryDescriptor(
        id: GitHubModuleID.module, name: "GitHub", apiVersion: 2, supportedSlots: [])
    public let manifest = ModuleManifest(
        stateVersion: GitHubModuleState.version, enableTitle: "Show pull requests",
        refresh: RefreshPolicy(intervalSeconds: 120, timeoutSeconds: 300, onActivation: true),
        sections: [
            ModuleSectionSpec(
                id: GitHubModuleID.needsYou, title: "Needs you", emptyText: "Nothing needs you right now.",
                raisesAttention: true),
            ModuleSectionSpec(id: GitHubModuleID.waiting, title: "Waiting", emptyText: "No pull requests waiting."),
            ModuleSectionSpec(id: GitHubModuleID.merged, title: "Merged"),
        ],
        facets: [ModuleFacetSpec(id: GitHubModuleID.owner, title: "Organizations", noun: "organization")],
        settings: [
            ModuleSettingSpec(id: "path", title: "GitHub CLI", kind: .path, isMachineLocal: true),
            ModuleSettingSpec(
                id: "keepsReviewed", title: "Keep pull requests you’ve reviewed", kind: .toggle(default: false)),
            ModuleSettingSpec(
                id: "keepTime", title: "Keep merged and closed",
                kind: .choice(
                    options: TerminalCardKeepTime.allCases.map(\.rawValue),
                    default: TerminalCardKeepTime.default.rawValue)),
        ],
        linkPatterns: [ModuleLinkPattern(host: "github.com", pathPattern: "^/[^/]+/[^/]+/pull/[0-9]+/?$")],
        reportsIdentity: true, hasDetails: true)

    private let client: any GitHubClient

    public init(client: any GitHubClient) { self.client = client }

    public func refresh(_ request: ModuleRequest) async throws -> ModuleRefreshResult {
        let configuration = GitHubModuleConfiguration(request.configuration)
        let pins = request.pins.compactMap(PullRequestReference.init(pin:))
        let known = try GitHubModuleState(request.state).pullRequests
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
        let reconciled = reconcileSnapshots(
            previous: start, incoming: result.snapshots, pins: pins, now: result.fetchedAt,
            keepTime: configuration.keepTime)
        let cards = configuration.keepsReviewed ? reconciled : droppingReviewedOnlyCards(reconciled, pins: pins)
        return ModuleRefreshResult(
            revision: request.revision, state: try GitHubModuleState(pullRequests: cards).moduleState,
            identity: ModuleIdentity(account: result.viewerLogin), board: Self.board(cards, pins: pins),
            isComplete: result.isComplete, warning: result.warning, refreshedAt: result.fetchedAt)
    }

    public func render(_ request: ModuleRequest) async throws -> ModuleBoard {
        let pins = request.pins.compactMap(PullRequestReference.init(pin:))
        return Self.board(try GitHubModuleState(request.state).pullRequests, pins: pins)
    }

    public func details(_ request: ModuleDetailsRequest) async throws -> ModuleDetails {
        guard
            let card = try GitHubModuleState(request.state).pullRequests.first(where: { $0.id == request.itemID })
        else { throw ModuleError.failed(GitHubError.unavailable.localizedDescription) }
        do {
            return try await client.details(for: card.reference).moduleDetails
        } catch let error as GitHubError {
            throw ModuleError.failed(error.localizedDescription)
        }
    }

    static func board(_ cards: [PullRequestSnapshot], pins: [PullRequestReference]) -> ModuleBoard {
        ModuleBoard(cards: cards.map { $0.moduleCard(isPinned: pins.contains($0.reference)) })
    }
}

extension PullRequestDetails {
    /// The checks, reviews and recent commits as detail blocks.
    public var moduleDetails: ModuleDetails {
        var blocks: [DetailBlock] = []
        if !checks.isEmpty {
            blocks.append(
                DetailBlock(
                    title: "Checks",
                    rows: checks.map {
                        let outcome = CheckOutcome(githubState: $0.state)
                        return DetailRow(
                            label: $0.name, value: $0.state.lowercased().replacingOccurrences(of: "_", with: " "),
                            url: $0.url?.absoluteString, tone: ModuleTone(outcome.tone))
                    }))
        }
        if !reviews.isEmpty {
            blocks.append(
                DetailBlock(
                    title: "Reviews",
                    rows: reviews.map {
                        DetailRow(label: $0.author, value: $0.state.lowercased().replacingOccurrences(of: "_", with: " "))
                    }))
        }
        if let commits, !commits.isEmpty {
            blocks.append(DetailBlock(title: "Commits", rows: commits.map { DetailRow(label: $0.headline) }))
        }
        return ModuleDetails(blocks: blocks, isComplete: isComplete, fetchedAt: fetchedAt)
    }
}
