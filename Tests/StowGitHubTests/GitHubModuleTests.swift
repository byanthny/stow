import Foundation
import StowCore
import StowExtensionSDK
import StowExtensions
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
        try await refresh(
            pins: pins, previous: previous, expectedViewerLogin: expectedViewerLogin, includeReviewed: false)
    }

    func refresh(
        pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String?,
        includeReviewed: Bool
    ) async throws -> GitHubRefreshResult {
        calls.append(
            .init(
                pins: pins, previous: previous, expectedViewerLogin: expectedViewerLogin,
                includeReviewed: includeReviewed))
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
        configuration: GitHubModuleConfiguration = .init(), selected: [String] = [], isStale: Bool = false
    ) throws -> ModuleRequest {
        ModuleRequest(
            instanceID: UUID(), revision: 7, requestedAt: Date(timeIntervalSince1970: 1_000),
            configuration: configuration.json,
            data: ModuleData(state: try GitHubModuleState(pullRequests: state).moduleState),
            pins: pins.map(\.modulePin),
            facetSelections: [BoardFacet.owner: selected], expectedIdentity: expected.map(ModuleIdentity.init),
            isStale: isStale)
    }

    private func saved(_ data: ModuleData) throws -> [PullRequestSnapshot] {
        try GitHubModuleState(data.state).pullRequests
    }

    private func memoryOnly(_ data: ModuleData) throws -> [PullRequestSnapshot] {
        try GitHubModuleState(ModuleState(data: data.memory)).pullRequests
    }

    func testARefreshReconcilesCardsAndReportsTheAccount() async throws {
        let fetched = Date(timeIntervalSince1970: 200)
        let client = FakeClient([
            .success(
                GitHubRefreshResult(
                    viewerLogin: "synthetic", snapshots: [card(mine)], warning: "Synthetic warning", fetchedAt: fetched)
            )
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
        let expected = reconcileSnapshots(
            previous: [card(theirs)], incoming: [card(mine)], pins: [theirs], now: fetched)
        XCTAssertEqual(try saved(result.data), expected)
        XCTAssertEqual(try memoryOnly(result.data), [])
        var drawn = try request(pins: [theirs], expected: "synthetic")
        drawn.data = result.data
        XCTAssertEqual(
            try module.render(drawn).cards,
            expected.map { $0.moduleCard(isPinned: $0.id == theirs.id, viewer: "synthetic") })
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
        XCTAssertEqual(try saved(off.data), [], "Off, cards only the search kept go")
        _ = try await module.refresh(try request(state: [reviewed], configuration: .init(keepsReviewed: true)))
        let calls = await client.calls
        XCTAssertEqual(calls.map(\.includeReviewed), [false, true])
        XCTAssertEqual(calls.map(\.previous.count), [0, 1])
    }

    func testSavedCardsDrawWithoutAClient() throws {
        let board = try GitHubModule().render(try request(state: [card(mine), card(theirs, state: "MERGED")]))
        XCTAssertEqual(board.cards.map(\.sectionID), ["waiting", "merged"])
    }

    func testWithoutAClientARefreshSaysGitHubIsUnavailable() async throws {
        do {
            _ = try await GitHubModule().refresh(try request(state: [card(mine)]))
            XCTFail("Nothing can refresh")
        } catch let error as ModuleError {
            XCTAssertEqual(error, .failed(GitHubError.unavailable.localizedDescription))
        }
    }

    func testCardsNoRefreshHasConfirmedNeverSayReady() throws {
        let ready = PullRequestSnapshot(
            reference: mine, title: "Synthetic", isViewerAuthor: true, isDraft: false, mergeable: "MERGEABLE",
            mergeStateStatus: "CLEAN", reviewDecision: "APPROVED", checksState: "SUCCESS", checksKnown: true,
            readinessIsComplete: true)
        let module = GitHubModule()
        let fresh = try XCTUnwrap(module.render(try request(state: [ready])).cards.first)
        XCTAssertEqual(fresh.status?.headline, "Ready to merge")
        XCTAssertEqual(fresh.outline, .success)
        let old = try XCTUnwrap(module.render(try request(state: [ready], isStale: true)).cards.first)
        XCTAssertTrue(old.isStale)
        XCTAssertNotEqual(old.status?.headline, "Ready to merge")
        XCTAssertNotEqual(old.status?.tone, .success)
        XCTAssertNil(old.outline)
    }

    func testARefreshStartsFromUnconfirmedCardsAsUnconfirmed() async throws {
        let client = FakeClient([.success(GitHubRefreshResult(viewerLogin: "synthetic", snapshots: []))])
        _ = try await GitHubModule(client: client).refresh(try request(state: [card(mine)], isStale: true))
        let calls = await client.calls
        XCTAssertEqual(calls.first?.previous.map(\.isStale), [true])
    }

    func testOtherOwnersCardsStayInMemoryWhenOnlySelectedOnesAreSaved() async throws {
        let pinned = PullRequestReference(owner: "Pinned", repository: "Lib", number: 3)
        let configuration = GitHubModuleConfiguration(keepsOnlySelectedOwners: true)
        let everyCard = [card(mine), card(theirs), card(pinned)]
        let client = FakeClient([
            .success(GitHubRefreshResult(viewerLogin: "synthetic", snapshots: everyCard)),
            .success(GitHubRefreshResult(viewerLogin: "synthetic", snapshots: everyCard)),
        ])
        let module = GitHubModule(client: client)
        var request = try request(
            pins: [pinned], expected: "synthetic", configuration: configuration, selected: ["EXAMPLE"])
        request.data = try await module.refresh(request).data
        XCTAssertEqual(Set(try saved(request.data).map(\.id)), [mine.id, pinned.id])
        XCTAssertEqual(try memoryOnly(request.data).map(\.id), [theirs.id])
        XCTAssertEqual(try module.render(request).cards.count, 3, "Cards kept in memory are on the board too")

        request.data = try await module.refresh(request).data
        let calls = await client.calls
        XCTAssertEqual(calls.last?.previous.count, 3, "A refresh starts from every known card")

        request.pins.append(theirs.modulePin)
        request.data = try module.apply(.pins, to: request)
        XCTAssertEqual(try memoryOnly(request.data), [], "A pinned card is saved")
        request.pins = []
        request.facetSelections = [BoardFacet.owner: ["other"]]
        request.data = try module.apply(.facetSelections, to: request)
        XCTAssertEqual(try saved(request.data).map(\.id), [theirs.id])
        XCTAssertEqual(try memoryOnly(request.data).count, 2)
        request.facetSelections = [BoardFacet.owner: []]
        request.data = try module.apply(.facetSelections, to: request)
        XCTAssertEqual(try saved(request.data).count, 3, "All organizations saves every card")
    }

    func testTooManyCardsLeaveThePinnedOnesAndThoseThatNeedYou() throws {
        let module = GitHubModule()
        var cards = (1...1_002).map {
            card(PullRequestReference(owner: "Example", repository: "App", number: $0), author: false)
        }
        cards[1_000].isViewerAuthor = true
        cards[1_000].reviewDecision = "CHANGES_REQUESTED"
        let pinned = cards[1_001].reference
        let request = try request(state: cards, pins: [pinned])
        let board = try ModuleHost(modules: [module]).render(request, moduleID: GitHubModuleID.module).get()
        XCTAssertEqual(board.cards.count, 1_000)
        XCTAssertTrue(board.cards.contains { $0.id == pinned.id })
        XCTAssertEqual(board.cards.first { $0.id == cards[1_000].id }?.sectionID, GitHubModuleID.needsYou)
    }

    func testAPullRequestSavedTwiceShowsOnce() throws {
        let request = try request(state: [card(mine), card(theirs), card(mine)])
        let board = try ModuleHost(modules: [GitHubModule()]).render(request, moduleID: GitHubModuleID.module).get()
        XCTAssertEqual(board.cards.map(\.id), [mine.id, theirs.id])
    }

    func testAPinNobodyFetchedShowsItsName() throws {
        let module = GitHubModule()
        var request = try request(state: [card(mine)], pins: [theirs])
        request.data = try module.apply(.pins, to: request)
        let drawn = try XCTUnwrap(module.render(request).cards.first { $0.id == theirs.id })
        XCTAssertEqual(drawn.title, theirs.displayName)
        XCTAssertTrue(drawn.isStale)
        let again = try module.apply(.pins, to: request)
        XCTAssertEqual(again, request.data, "A pin with a card adds nothing")
    }

    func testChangedSettingsDropWhatTheyNoLongerKeep() throws {
        var reviewed = card(theirs, author: false)
        reviewed.isReviewedByViewer = true
        let module = GitHubModule()
        var request = try request(state: [card(mine), reviewed], configuration: .init(keepsReviewed: true))
        XCTAssertEqual(try module.apply(.configuration, to: request), request.data)
        request.configuration = GitHubModuleConfiguration().json
        XCTAssertEqual(try saved(try module.apply(.configuration, to: request)).map(\.id), [mine.id])
    }

    func testDetailsJoinTheCardTheyWereFetchedFor() async throws {
        let module = GitHubModule(client: FakeClient([]))
        var request = try request(state: [card(mine), card(theirs)])
        let fetched = try await module.details(
            ModuleDetailsRequest(instanceID: UUID(), itemID: mine.id, data: request.data))
        request.data = try module.apply(.details([mine.id: fetched]), to: request)
        let cards = try module.render(request).cards
        XCTAssertEqual(cards.first?.details?.blocks.map(\.title), [nil, nil, "Recent commits"])
        XCTAssertEqual(cards.first?.details?.fetchedAt, Date(timeIntervalSince1970: 9))
        XCTAssertNil(cards.last?.details)

        let older = PullRequestDetails(checks: [], fetchedAt: Date(timeIntervalSince1970: 8))
        let change = ModuleChange.details([mine.id: try ModuleJSON.value(of: older)])
        XCTAssertEqual(try module.apply(change, to: request), request.data, "Newer details stay")
    }

    func testDetailsNeedACardAndAClient() async throws {
        let data = try request(state: [card(mine)]).data
        for (module, id) in [(GitHubModule(), mine.id), (GitHubModule(client: FakeClient([])), theirs.id)] {
            do {
                _ = try await module.details(ModuleDetailsRequest(instanceID: UUID(), itemID: id, data: data))
                XCTFail("There is nothing to fetch")
            } catch let error as ModuleError {
                XCTAssertEqual(error, .failed(GitHubError.unavailable.localizedDescription))
            }
        }
    }

    func testTheManifestPassesTheHostsChecks() {
        let module = GitHubModule(client: FakeClient([]))
        XCTAssertEqual(module.descriptor.apiVersion, 2)
        XCTAssertEqual(ModuleRegistry(modules: [module]).failures, [:])
        XCTAssertEqual(module.manifest.sections.map(\.id), ["needsYou", "waiting", "merged"])
        XCTAssertTrue(module.manifest.refresh.intervalSeconds >= 60)
    }
}
