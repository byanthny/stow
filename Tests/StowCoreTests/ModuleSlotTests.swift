import Foundation
import StowExtensionSDK
import XCTest

@testable import StowCore

final class ModuleSlotTests: XCTestCase {
    func testNumbersGitHubNeverGivesAreLeftOut() throws {
        func reference(_ number: Int) -> PullRequestReference {
            PullRequestReference(owner: "example", repository: "app", number: number)
        }
        var state = AppState()
        state.pins = [0, 1, Int(Int32.max), Int(Int32.max) + 1, .max].map(reference)
        state.pullRequests = state.pins.map { PullRequestSnapshot(reference: $0, title: "Synthetic") }
        let read = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(read.pins.map(\.number), [1, Int(Int32.max)])
        XCTAssertEqual(read.pullRequests.map(\.reference), read.pins)
        XCTAssertNoThrow(try read.githubState())
    }

    func testAMovedItemTakesItsPinDismissalAndNotesAlong() throws {
        let (old, new) = (
            PullRequestReference(owner: "example", repository: "old", number: 1),
            PullRequestReference(owner: "example", repository: "new", number: 1)
        )
        let (earlier, later) = (Date(timeIntervalSince1970: 1), Date(timeIntervalSince1970: 2))
        var slot = ModuleSlot(
            pins: [old.modulePin, new.modulePin], dismissedItemIDs: ["other", old.id], seenAt: [old.id: later, new.id: earlier])
        var known = slot
        slot.move([old.id: new.modulePin], knownItemIDs: [old.id])
        XCTAssertEqual(slot.pins, [new.modulePin])
        XCTAssertEqual(slot.dismissedItemIDs, ["other", new.id])
        XCTAssertEqual(slot.seenAt, [new.id: later])
        known.move([old.id: new.modulePin], knownItemIDs: [old.id, new.id])
        XCTAssertEqual(known.dismissedItemIDs, ["other"], "The card that stays was never dismissed")

        let module = GitHubModuleID.module
        let moved = [old.id: new.modulePin]
        XCTAssertEqual(NoteLink.pullRequest(old).following(moved, in: module), .pullRequest(new))
        XCTAssertEqual(NoteLink.pullRequest(old).following(moved, in: "org.example.other"), .pullRequest(old))
        XCTAssertEqual(NoteLink.pullRequest(new).following(moved, in: module), .pullRequest(new))
    }

    private func state() -> AppState {
        var state = AppState()
        let reference = PullRequestReference(owner: "Example", repository: "Desktop", number: 27)
        let other = PullRequestReference(owner: "acme", repository: "Lib", number: 3)
        state.pins = [reference]
        state.dismissedIDs = [other.id]
        state.viewerLogin = "synthetic"
        state.ownerSelection = OwnerSelection(["Example"])
        state.reviewSeenAt = [reference.id: Date(timeIntervalSinceReferenceDate: 799_900_000.5)]
        state.lastRefreshAt = Date(timeIntervalSinceReferenceDate: 800_000_000.123)
        state.pullRequests = [
            PullRequestSnapshot(
                reference: reference, title: "Synthetic change", isViewerAuthor: true, reviewDecision: "APPROVED",
                checksState: "SUCCESS", checksKnown: true, readinessIsComplete: true,
                createdAt: Date(timeIntervalSinceReferenceDate: 799_000_000.5),
                fetchedAt: Date(timeIntervalSinceReferenceDate: 800_000_000.987654),
                observedStateSince: Date(timeIntervalSinceReferenceDate: 799_500_000.25),
                details: PullRequestDetails(
                    checks: [CheckSummary(name: "build", state: "SUCCESS")],
                    fetchedAt: Date(timeIntervalSinceReferenceDate: 800_000_001.75))),
            PullRequestSnapshot(
                reference: other, title: "Other", state: "MERGED",
                terminalObservedAt: Date(timeIntervalSinceReferenceDate: 800_000_002)),
        ]
        state.notes = [Note(markdown: "# Synthetic", pullRequest: reference)]
        return state
    }

    private func encoded(_ state: AppState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(state)
    }

    func testTheSlotWritesBackTheSameState() throws {
        let original = state()
        var cleared = original
        cleared.pullRequests = []
        cleared.pins = []
        cleared.dismissedIDs = []
        cleared.ownerSelection = OwnerSelection()
        cleared.reviewSeenAt = [:]
        cleared.viewerLogin = nil
        cleared.lastRefreshAt = nil
        cleared.githubSlot = original.githubSlot
        try cleared.setGitHubState(try original.githubState())
        XCTAssertEqual(cleared, original, "Dates keep their full precision")
        XCTAssertEqual(try encoded(cleared), try encoded(original))
    }

    func testTheSlotHoldsGitHubsData() throws {
        var original = state()
        let slot = original.githubSlot
        XCTAssertEqual(slot.pins.map(\.itemID), ["github.com/example/desktop/27"])
        XCTAssertTrue(slot.isPinned("github.com/example/desktop/27"))
        XCTAssertFalse(slot.isPinned("github.com/acme/lib/3"))
        XCTAssertEqual(slot.dismissedItemIDs, ["github.com/acme/lib/3"])
        XCTAssertEqual(slot.facetSelections, [BoardFacet.owner: ["Example"]])
        XCTAssertEqual(slot.seenAt, original.reviewSeenAt)
        XCTAssertEqual(slot.identity, ModuleIdentity(account: "synthetic"))
        XCTAssertEqual(GitHubModuleConfiguration(slot.configuration), GitHubModuleConfiguration())
        let saved = try original.githubState()
        XCTAssertEqual(try GitHubModuleState(saved).pullRequests, original.pullRequests)
        XCTAssertEqual(saved.version, GitHubModuleState.version)
        original.keepsReviewedPullRequests = true
        original.keepsOnlySelectedOwners = true
        original.terminalCardKeepTime = .week
        XCTAssertEqual(
            GitHubModuleConfiguration(original.githubSlot.configuration),
            GitHubModuleConfiguration(keepsReviewed: true, keepTime: .week, keepsOnlySelectedOwners: true))
    }

    func testAPinWithoutItsReferenceIsLeftOut() {
        var slot = state().githubSlot
        slot.pins.append(ModulePin(itemID: "github.com/acme/lib/9"))
        slot.pins.append(
            ModulePin(
                itemID: "github.com/acme/lib/10",
                data: PullRequestReference(owner: "acme", repository: "lib", number: 11).modulePin.data))
        var applied = AppState()
        applied.githubSlot = slot
        XCTAssertEqual(applied.pins.map(\.id), ["github.com/example/desktop/27"])
    }

    func testAPinCarriesTheWholeReference() throws {
        let reference = PullRequestReference(owner: "Example", repository: "Desktop", number: 27)
        let pin = reference.modulePin
        XCTAssertEqual(pin.data, try JSONValue(encoding: reference), "The same data as the saved reference")
        let read = try XCTUnwrap(PullRequestReference(pin: pin))
        XCTAssertEqual([read.owner, read.repository], ["Example", "Desktop"], "With its spelling")
    }

    func testModuleValuesKeepNumbersFlagsAndDatesExactly() throws {
        struct Sample: Codable, Equatable {
            var one = 1
            var zero = 0
            var yes = true
            var no = false
            var fraction = 0.1
            var large = 1_234_567_890_123
            var text = "é 合 👩‍👩‍👧‍👦 \" \\ /"
            var missing: String?
            var nested = [["a": [1.5, 2]], [:]]
            var date = Date(timeIntervalSinceReferenceDate: 800_000_000.123_456_7)
        }
        let value = try JSONValue(encoding: Sample())
        XCTAssertEqual(value, try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(Sample())))
        guard case .object(let object) = value else { return XCTFail("An object stays an object") }
        XCTAssertEqual(object["one"], .number(1), "1 is not true")
        XCTAssertEqual(object["yes"], .bool(true))
        XCTAssertEqual(try value.decoded(as: Sample.self), Sample())
        XCTAssertEqual(try JSONValue(encoding: "text"), .string("text"))
        var seconds = 700_000_000.0
        for _ in 0..<2_000 {
            seconds += 12_345.678_9
            let date = Date(timeIntervalSinceReferenceDate: seconds)
            XCTAssertEqual(try JSONValue(encoding: date).decoded(as: Date.self), date)
        }
    }

    func testEmptyModuleStateReadsAsNoCards() throws {
        XCTAssertEqual(try GitHubModuleState(ModuleState()).pullRequests, [])
        XCTAssertThrowsError(try GitHubModuleState(ModuleState(data: .string("not cards"))))
    }

    func testConfigurationFallsBackToDefaults() {
        XCTAssertEqual(GitHubModuleConfiguration(.null), GitHubModuleConfiguration())
        let read = GitHubModuleConfiguration(.object(["keepsReviewed": .bool(true), "keepTime": .string("someday")]))
        XCTAssertEqual(read, GitHubModuleConfiguration(keepsReviewed: true, keepTime: .default))
        let configuration = GitHubModuleConfiguration(
            keepsReviewed: true, keepTime: .week, keepsOnlySelectedOwners: true)
        XCTAssertEqual(GitHubModuleConfiguration(configuration.json), configuration)
    }
}
