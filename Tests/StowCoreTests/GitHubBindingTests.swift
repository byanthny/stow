import Foundation
import StowExtensionSDK
import XCTest

@testable import StowCore

final class GitHubBindingTests: XCTestCase {
    private func state() -> AppState {
        var state = AppState()
        let reference = PullRequestReference(owner: "Example", repository: "Desktop", number: 27)
        let other = PullRequestReference(owner: "acme", repository: "Lib", number: 3)
        state.pins = [reference]
        state.dismissedIDs = [other.id]
        state.viewerLogin = "synthetic"
        state.lastRefreshAt = Date(timeIntervalSinceReferenceDate: 800_000_000.123)
        state.pullRequests = [
            PullRequestSnapshot(
                reference: reference, title: "Synthetic change", isViewerAuthor: true, reviewDecision: "APPROVED",
                checksState: "SUCCESS", checksKnown: true, readinessIsComplete: true,
                createdAt: Date(timeIntervalSinceReferenceDate: 799_000_000.5), fetchedAt: Date(timeIntervalSinceReferenceDate: 800_000_000.987654),
                observedStateSince: Date(timeIntervalSinceReferenceDate: 799_500_000.25),
                details: PullRequestDetails(checks: [CheckSummary(name: "build", state: "SUCCESS")], fetchedAt: Date(timeIntervalSinceReferenceDate: 800_000_001.75))),
            PullRequestSnapshot(reference: other, title: "Other", state: "MERGED", terminalObservedAt: Date(timeIntervalSinceReferenceDate: 800_000_002)),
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
        let slot = try GitHubSchema1Binding.slot(from: original)
        var cleared = original
        cleared.pullRequests = []
        cleared.pins = []
        cleared.dismissedIDs = []
        cleared.viewerLogin = nil
        cleared.lastRefreshAt = nil
        try GitHubSchema1Binding.apply(slot, to: &cleared)
        XCTAssertEqual(cleared, original, "Dates keep their full precision")
        XCTAssertEqual(try encoded(cleared), try encoded(original))
    }

    func testTheSlotHoldsGitHubsData() throws {
        let original = state()
        let slot = try GitHubSchema1Binding.slot(from: original)
        XCTAssertEqual(slot.pins.map(\.itemID), ["github.com/example/desktop/27"])
        XCTAssertEqual(slot.dismissedItemIDs, ["github.com/acme/lib/3"])
        XCTAssertEqual(slot.identity, ModuleIdentity(account: "synthetic"))
        XCTAssertEqual(try GitHubModuleState(slot.state).pullRequests, original.pullRequests)
        XCTAssertEqual(slot.state.version, GitHubModuleState.version)
    }

    func testAPinWithoutItsReferenceIsLeftOut() throws {
        var slot = try GitHubSchema1Binding.slot(from: state())
        slot.pins.append(ModulePin(itemID: "github.com/acme/lib/9"))
        slot.pins.append(ModulePin(itemID: "github.com/acme/lib/10", data: try PullRequestReference(owner: "acme", repository: "lib", number: 11).modulePin.data))
        var applied = AppState()
        try GitHubSchema1Binding.apply(slot, to: &applied)
        XCTAssertEqual(applied.pins.map(\.id), ["github.com/example/desktop/27"])
    }

    func testEmptyModuleStateReadsAsNoCards() throws {
        XCTAssertEqual(try GitHubModuleState(ModuleState()).pullRequests, [])
        XCTAssertThrowsError(try GitHubModuleState(ModuleState(data: .string("not cards"))))
    }

    func testConfigurationFallsBackToDefaults() {
        XCTAssertEqual(GitHubModuleConfiguration(.null), GitHubModuleConfiguration())
        let read = GitHubModuleConfiguration(.object(["keepsReviewed": .bool(true), "keepTime": .string("someday")]))
        XCTAssertEqual(read, GitHubModuleConfiguration(keepsReviewed: true, keepTime: .default))
        let configuration = GitHubModuleConfiguration(keepsReviewed: true, keepTime: .week)
        XCTAssertEqual(GitHubModuleConfiguration(configuration.json), configuration)
    }
}
