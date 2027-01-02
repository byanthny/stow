import Foundation
import StowCore
import StowExtensionSDK
import StowGitHub
import XCTest

@testable import Stow

/// The board's cards as a module draws them from what the profile saved: when they say something about now, and what
/// refreshes, details, pins and dismissals change. Synthetic state in temporary folders and a synthetic client.
@MainActor
final class ModuleCardsTests: XCTestCase {
    private let ready = PullRequestSnapshot(
        reference: .init(owner: "acme", repository: "app", number: 1), title: "Synthetic ready card",
        isViewerAuthor: true, state: "OPEN", isDraft: false, mergeable: "MERGEABLE", mergeStateStatus: "CLEAN",
        reviewDecision: "APPROVED", checksState: "SUCCESS", checksKnown: true, readinessIsComplete: true)

    func testCardsSayReadyOnlyOnceARefreshConfirmsThem() async throws {
        let (store, client) = try await startStore()
        var card = try XCTUnwrap(store.boardCards.first?.card)
        XCTAssertEqual(card.title, "Synthetic ready card", "Saved cards show before the first refresh")
        XCTAssertTrue(card.isStale)
        XCTAssertNotEqual(card.status?.headline, "Ready to merge")
        XCTAssertNil(card.outline)

        await store.refresh()
        card = try XCTUnwrap(store.boardCards.first?.card)
        XCTAssertFalse(card.isStale)
        XCTAssertEqual(card.status?.headline, "Ready to merge")
        let saved = store.base.pullRequests

        await client.set(failure: .requestFailed)
        await store.refresh()
        card = try XCTUnwrap(store.boardCards.first?.card)
        XCTAssertTrue(card.isStale)
        XCTAssertNotEqual(card.status?.headline, "Ready to merge")
        XCTAssertNotNil(store.github.message)
        XCTAssertEqual(store.base.pullRequests, saved, "A failed refresh keeps the last good cards")

        await client.set(failure: nil)
        await store.refresh()
        XCTAssertEqual(store.boardCards.first?.card.status?.headline, "Ready to merge")
        XCTAssertNil(store.github.message)
    }

    func testAnEmptySectionSaysNothingNeedsYouOnlyOnceARefreshConfirmsIt() async throws {
        let others = card(2, "Synthetic card of another owner", owner: "beta")
        let (store, client) = try await startStore { call, _ in
            GitHubRefreshResult(
                viewerLogin: "synthetic-viewer", snapshots: call == 4 ? [others] : [], isComplete: call != 2)
        }
        store.base.pullRequests = []
        var text: String? { store.section(.waiting)?.emptyText }
        XCTAssertEqual(text, "Not refreshed.")
        await client.set(failure: .requestFailed)
        await store.refresh()
        XCTAssertEqual(text, "Not refreshed.")
        await client.set(failure: nil)
        await client.hold()
        let refresh = Task { await store.refresh() }
        let holding = await waitUntil { await client.isHolding }
        XCTAssertTrue(holding)
        XCTAssertEqual(text, "Checking…")
        await client.release()
        await refresh.value
        XCTAssertEqual(text, "Nothing found, but the last refresh was incomplete.")
        await store.refresh()
        XCTAssertEqual(text, "No pull requests waiting.")
        await store.refresh()
        XCTAssertEqual(store.section(.waiting)?.cards.count, 1)
        XCTAssertNil(text)
        store.setOwnerSelection(OwnerSelection(["acme"]))
        XCTAssertEqual(text, "Nothing from the selected organizations.")
    }

    func testARenamedRepositoryTakesItsPinAndNotesAlong() async throws {
        let (old, new) = (ready.reference, PullRequestReference(owner: "acme", repository: "renamed", number: 1))
        var moved = ready
        moved.reference = new
        let result = GitHubRefreshResult(viewerLogin: "synthetic-viewer", snapshots: [moved], moved: [old.id: new])
        let (store, _) = try await startStore { _, _ in result }
        store.pin(old)
        let note = store.addNote("Synthetic", reference: old)
        await store.refresh()
        XCTAssertEqual(store.boardCards.map(\.card.id), [new.id])
        XCTAssertEqual(store.boardCards.map(\.isPinned), [true])
        XCTAssertEqual(store.note(note)?.pullRequest, new)
    }

    func testTurningGitHubOffAndOnAgainWaitsForARefresh() async throws {
        let (store, client) = try await startStore()
        await store.refresh()
        store.setGitHubEnabled(false)
        XCTAssertTrue(store.boardCards.isEmpty, "A module that's off shows no cards")
        await client.hold()
        store.setGitHubEnabled(true)
        XCTAssertEqual(store.boardCards.map(\.card.isStale), [true])
        await client.release()
        let refreshed = await waitUntil { store.boardCards.map(\.card.isStale) == [false] }
        XCTAssertTrue(refreshed)
    }

    func testARefreshThatWaitedStartsFromTheCardsTheOneBeforeItBrought() async throws {
        let (ready, fresh) = (self.ready, card(2, "Synthetic new card"))
        let (store, client) = try await startStore { call, previous in
            call == 1
                ? .init(viewerLogin: "synthetic-viewer", snapshots: [ready, fresh])
                : .init(viewerLogin: "synthetic-viewer", snapshots: previous, isComplete: false)
        }
        try await overlapRefreshes(store, client)
        XCTAssertEqual(
            Set(store.base.pullRequests.map(\.title)).subtracting(["beta/lib #3"]),
            ["Synthetic ready card", "Synthetic new card"], "An incomplete refresh keeps the cards just brought")
        XCTAssertNotNil(store.github.message)
    }

    func testAnAccountThatChangesBetweenOverlappingRefreshesIsReported() async throws {
        let ready = self.ready
        let (store, client) = try await startStore { call, _ in
            .init(viewerLogin: call == 1 ? "first-viewer" : "second-viewer", snapshots: [ready])
        }
        try await overlapRefreshes(store, client)
        XCTAssertEqual(store.base.viewerLogin, "first-viewer")
        XCTAssertEqual(store.github.mismatch?.account, "second-viewer")
    }

    func testDetailsThatArriveDuringARefreshStay() async throws {
        let (store, client) = try await startStore()
        await client.hold()
        let refresh = Task { await store.refresh() }
        let holding = await waitUntil { await client.isHolding }
        XCTAssertTrue(holding)
        store.toggleDetails(ready.reference)
        let fetched = await waitUntil { store.loadingDetails.isEmpty }
        XCTAssertTrue(fetched)
        XCTAssertEqual(store.boardCards.first?.card.details?.blocks.first?.rows.map(\.label), ["build"])
        await client.release()
        await refresh.value
        XCTAssertEqual(store.boardCards.first?.card.details?.blocks.first?.rows.map(\.label), ["build"])
        XCTAssertEqual(store.base.pullRequests.first?.details?.checks.map(\.name), ["build"])
    }

    func testAPinWithNoCardShowsItsNameAndIsRemovedAgain() async throws {
        let (store, client) = try await startStore()
        await client.set(failure: .requestFailed)
        let reference = PullRequestReference(owner: "beta", repository: "lib", number: 2)
        store.dismiss(reference)
        store.pin(reference)
        let card = try XCTUnwrap(store.boardCards.first { $0.id == reference.item })
        XCTAssertEqual(card.card.title, reference.displayName)
        XCTAssertTrue(card.isPinned)
        XCTAssertEqual(store.base.pins, [reference])
        XCTAssertEqual(store.base.dismissedIDs, [], "Pinning brings a dismissed card back")
        store.togglePin(reference)
        XCTAssertEqual(store.base.pins, [])
    }

    func testDismissedCardsKeepTheirTitlesWhileGitHubIsOff() async throws {
        let (store, _) = try await startStore()
        store.dismiss(ready.reference)
        store.base.dismissedIDs.append("github.com/acme/app/99")
        XCTAssertTrue(store.boardCards.isEmpty)
        store.setGitHubEnabled(false)
        XCTAssertEqual(store.dismissedCards.map(\.title), ["Synthetic ready card", "github.com/acme/app/99"])
        store.restoreDismissal(ready.reference.item)
        XCTAssertEqual(store.dismissedCards.map(\.title), ["github.com/acme/app/99"])
        store.setGitHubEnabled(true)
        XCTAssertEqual(store.boardCards.map(\.card.title), ["Synthetic ready card"])
    }

    func testAnotherModulesCardsPinsAndDismissalsComeBackAfterAQuit() async throws {
        let folder = try makeFolder()
        let stateURL = folder.appendingPathComponent("state.json")
        let id = ReadingsModule.id
        func makeStore() async -> AppStore {
            let store = AppStore(stateURL: stateURL, accessoryProviders: [], modules: [ReadingsModule()])
            await store.start()
            return store
        }
        let first = await makeStore()
        first.setModule(id, on: true)
        await first.refreshNow(id)
        XCTAssertEqual(first.cards(in: id).map(\.card.title), ["one", "two", "three"])
        first.togglePin(try XCTUnwrap(first.boardCards.first { $0.card.id == "three" }))
        first.dismiss(ModuleItemKey(moduleID: id, itemID: "two"))
        first.stop()
        let saved = await first.saveAndClose()
        XCTAssertTrue(saved)

        let second = await makeStore()
        XCTAssertEqual(second.cards(in: id).map(\.card.title), ["three", "one"])
        XCTAssertEqual(second.cards(in: id).map(\.isPinned), [true, false])
        XCTAssertEqual(second.dismissedCards.map(\.title), ["two"])
        // Off, it draws nothing, also not for the names in Settings.
        second.setModule(id, on: false)
        XCTAssertTrue(second.boardCards.isEmpty)
        second.stop()
        _ = await second.saveAndClose()
        let third = await makeStore()
        XCTAssertEqual(third.dismissedCards.map(\.item.itemID), ["two"])
        XCTAssertNil(third.run(of: id).drawn)
        third.stop()
    }

    // MARK: helpers

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("StowCards-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func card(_ number: Int, _ title: String, owner: String = "acme") -> PullRequestSnapshot {
        PullRequestSnapshot(
            reference: .init(owner: owner, repository: "app", number: number), title: title, isViewerAuthor: true)
    }

    /// Pins during a refresh, which asks for another one, and waits for both.
    private func overlapRefreshes(_ store: AppStore, _ client: ReadyClient) async throws {
        await client.hold()
        let first = Task { await store.refresh() }
        let holding = await waitUntil { await client.isHolding }
        XCTAssertTrue(holding)
        store.pin(PullRequestReference(owner: "beta", repository: "lib", number: 3))
        let waiting = Array(store.ownedTasks.values)
        XCTAssertFalse(waiting.isEmpty)
        await client.release()
        await first.value
        for task in waiting { await task.value }
        let calls = await client.calls
        XCTAssertGreaterThan(calls, 1, "The pin gets a refresh of its own")
    }

    /// A started store with GitHub on and the ready card saved, answered by a client that holds it too, or by `answer`.
    private func startStore(
        answer: (@Sendable (Int, [PullRequestSnapshot]) -> GitHubRefreshResult)? = nil
    ) async throws -> (AppStore, ReadyClient) {
        let stateURL = try makeFolder().appendingPathComponent("state.json")
        var state = AppState()
        state.githubEnabled = true
        state.pullRequests = [ready]
        try await StateRepository(url: stateURL).save(state)
        let client = ReadyClient(card: ready, answer: answer)
        let store = AppStore(stateURL: stateURL, githubClient: client, accessoryProviders: [])
        await store.start()
        addTeardownBlock { @MainActor in store.stop() }
        return (store, client)
    }

    private func waitUntil(_ predicate: @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<500 {
            if await predicate() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
}

/// Three cards kept as the module's saved data.
private struct ReadingsModule: StowModule {
    static let id = "org.example.readings"
    let descriptor = AccessoryDescriptor.module(id: id, name: "Readings")
    let manifest = ModuleManifest(
        enableTitle: "Show readings", summary: "Synthetic readings.",
        refresh: RefreshPolicy(intervalSeconds: 3_600, timeoutSeconds: 10),
        sections: [ModuleSectionSpec(id: id, title: "Readings")])

    func refresh(_ request: ModuleRequest) async throws -> ModuleRefreshResult {
        ModuleRefreshResult(
            revision: request.revision,
            data: ModuleData(state: ModuleState(data: try JSONValue(encoding: ["one", "two", "three"]))))
    }

    func render(_ request: ModuleRequest) throws -> ModuleBoard {
        let names = (try? request.data.state.data.decoded(as: [String].self)) ?? []
        return ModuleBoard(
            cards: names.map { ModuleCard(id: $0, sectionID: Self.id, title: $0, isStale: request.isStale) })
    }
}

/// Answers with one card, after a hold when asked to.
private actor ReadyClient: GitHubClient {
    let card: PullRequestSnapshot
    /// Answers in place of the card, given how many refreshes were asked for and the cards this one starts from.
    let answer: (@Sendable (Int, [PullRequestSnapshot]) -> GitHubRefreshResult)?
    private(set) var calls = 0
    private var failure: GitHubError?
    private var holds = false
    private var held: [CheckedContinuation<Void, Never>] = []

    init(card: PullRequestSnapshot, answer: (@Sendable (Int, [PullRequestSnapshot]) -> GitHubRefreshResult)?) {
        self.card = card
        self.answer = answer
    }

    var isHolding: Bool { !held.isEmpty }
    func set(failure: GitHubError?) { self.failure = failure }
    func hold() { holds = true }
    func release() {
        holds = false
        for continuation in held { continuation.resume() }
        held.removeAll()
    }

    func refresh(pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String?)
        async throws -> GitHubRefreshResult
    {
        calls += 1
        let call = calls
        if holds { await withCheckedContinuation { held.append($0) } }
        if let failure { throw failure }
        if let answer { return answer(call, previous) }
        return .init(viewerLogin: "synthetic-viewer", snapshots: [card])
    }

    func details(for reference: PullRequestReference) async throws -> PullRequestDetails {
        PullRequestDetails(checks: [CheckSummary(name: "build", state: "SUCCESS")])
    }
}
