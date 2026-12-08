import Foundation
import StowCore
import StowExtensionSDK
import StowGitHub
import XCTest

/// Answers each refresh with the next result and records what it was asked.
private actor FakeClient: GitHubClient {
    struct Call: Sendable {
        var pins: [PullRequestReference]
        var previous: [PullRequestSnapshot]
        var expectedViewerLogin: String?
        var includeReviewed: Bool
    }
    private var answers: [Result<GitHubRefreshResult, GitHubError>]
    private(set) var calls: [Call] = []

    init(_ answers: [Result<GitHubRefreshResult, GitHubError>]) { self.answers = answers }

    func refresh(pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String?)
        async throws -> GitHubRefreshResult
    {
        try await refresh(pins: pins, previous: previous, expectedViewerLogin: expectedViewerLogin, includeReviewed: false)
    }

    func refresh(
        pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String?,
        includeReviewed: Bool
    ) async throws -> GitHubRefreshResult {
        calls.append(.init(pins: pins, previous: previous, expectedViewerLogin: expectedViewerLogin, includeReviewed: includeReviewed))
        return try answers.removeFirst().get()
    }

    func details(for reference: PullRequestReference) async throws -> PullRequestDetails {
        PullRequestDetails(
            checks: [CheckSummary(name: "build", state: "SUCCESS", url: URL(string: "https://example.com/build"))],
            reviews: [ReviewSummary(author: "synthetic", state: "APPROVED")],
            commits: [CommitSummary(headline: "Synthetic commit")], fetchedAt: Date(timeIntervalSince1970: 9))
    }
}

final class GitHubModuleTests: XCTestCase {
    private let mine = PullRequestReference(owner: "Example", repository: "App", number: 1)
    private let theirs = PullRequestReference(owner: "Other", repository: "Lib", number: 2)

    private func card(_ reference: PullRequestReference, author: Bool = true, state: String = "OPEN")
        -> PullRequestSnapshot
    {
        PullRequestSnapshot(
            reference: reference, title: "Synthetic \(reference.number)", isViewerAuthor: author, state: state,
            isDraft: false, fetchedAt: Date(timeIntervalSince1970: 100.25),
            observedStateSince: Date(timeIntervalSince1970: 50.5))
    }

    private func request(
        state: [PullRequestSnapshot] = [], pins: [PullRequestReference] = [], expected: String? = nil,
        configuration: GitHubModuleConfiguration = .init()
    ) throws -> ModuleRequest {
        ModuleRequest(
            instanceID: UUID(), revision: 7, configuration: configuration.json,
            state: try GitHubModuleState(pullRequests: state).moduleState, pins: try pins.map { try $0.modulePin },
            expectedIdentity: expected.map(ModuleIdentity.init))
    }

    func testARefreshReconcilesCardsAndReportsTheAccount() async throws {
        let fetched = Date(timeIntervalSince1970: 200)
        let client = FakeClient([
            .success(GitHubRefreshResult(viewerLogin: "synthetic", snapshots: [card(mine)], warning: "Synthetic warning", fetchedAt: fetched))
        ])
        let module = GitHubModule(client: client)
        let result = try await module.refresh(try request(state: [card(theirs)], pins: [theirs], expected: "synthetic"))
        XCTAssertEqual(result.revision, 7)
        XCTAssertEqual(result.identity, ModuleIdentity(account: "synthetic"))
        XCTAssertEqual(result.warning, "Synthetic warning")
        XCTAssertEqual(result.refreshedAt, fetched)
        let calls = await client.calls
        XCTAssertEqual(calls.first?.pins, [theirs], "Pins reach the client with their spelling")
        XCTAssertEqual(calls.first?.expectedViewerLogin, "synthetic")
        let expected = reconcileSnapshots(previous: [card(theirs)], incoming: [card(mine)], pins: [theirs], now: fetched)
        XCTAssertEqual(try GitHubModuleState(result.state).pullRequests, expected)
        XCTAssertEqual(result.board.cards.map(\.id), expected.map(\.id))
        XCTAssertEqual(result.board.cards.first { $0.id == theirs.id }, expected.first { $0.id == theirs.id }?.moduleCard(isPinned: true))
    }

    func testAnotherAccountIsAnIdentityMismatch() async throws {
        let module = GitHubModule(client: FakeClient([.failure(.accountMismatch(actualLogin: "other"))]))
        do {
            _ = try await module.refresh(try request(expected: "synthetic"))
            XCTFail("Another account must not refresh")
        } catch let error as ModuleError {
            XCTAssertEqual(error, .identityMismatch(.init(account: "other")))
        }
    }

    func testAFailureKeepsGitHubsMessage() async throws {
        let module = GitHubModule(client: FakeClient([.failure(.authenticationRequired)]))
        do {
            _ = try await module.refresh(try request())
            XCTFail("The refresh fails")
        } catch let error as ModuleError {
            XCTAssertEqual(error, .failed(GitHubError.authenticationRequired.localizedDescription))
        }
    }

    func testTheReviewedSearchRunsOnlyWhenConfigured() async throws {
        var reviewed = card(theirs, author: false)
        reviewed.isReviewedByViewer = true
        let client = FakeClient([
            .success(GitHubRefreshResult(viewerLogin: "synthetic", snapshots: [])),
            .success(GitHubRefreshResult(viewerLogin: "synthetic", snapshots: [])),
        ])
        let module = GitHubModule(client: client)
        let off = try await module.refresh(try request(state: [reviewed]))
        XCTAssertEqual(try GitHubModuleState(off.state).pullRequests, [], "Off, cards only the search kept go")
        _ = try await module.refresh(try request(state: [reviewed], configuration: .init(keepsReviewed: true)))
        let calls = await client.calls
        XCTAssertEqual(calls.map(\.includeReviewed), [false, true])
        XCTAssertEqual(calls.map(\.previous.count), [0, 1])
    }

    func testRenderingNeedsNoNetwork() async throws {
        let module = GitHubModule(client: FakeClient([]))
        let board = try await module.render(try request(state: [card(mine), card(theirs, state: "MERGED")]))
        XCTAssertEqual(board.cards.map(\.sectionID), ["waiting", "merged"])
    }

    func testDetailsBecomeBlocks() async throws {
        let module = GitHubModule(client: FakeClient([]))
        let state = try GitHubModuleState(pullRequests: [card(mine)]).moduleState
        let details = try await module.details(ModuleDetailsRequest(instanceID: UUID(), itemID: mine.id, state: state))
        XCTAssertEqual(details.blocks.map(\.title), ["Checks", "Reviews", "Commits"])
        XCTAssertEqual(details.blocks[0].rows, [DetailRow(label: "build", value: "success", url: "https://example.com/build", tone: .success)])
        XCTAssertEqual(details.fetchedAt, Date(timeIntervalSince1970: 9))
    }

    func testTheManifestPassesTheHostsChecks() {
        let module = GitHubModule(client: FakeClient([]))
        XCTAssertEqual(module.descriptor.apiVersion, 2)
        XCTAssertEqual(module.manifest.sections.map(\.id), ["needsYou", "waiting", "merged"])
        XCTAssertTrue(module.manifest.refresh.intervalSeconds >= 60)
    }
}
