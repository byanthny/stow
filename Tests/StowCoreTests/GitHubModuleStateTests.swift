import Foundation
import StowExtensionSDK
import XCTest

@testable import StowCore

final class GitHubModuleStateTests: XCTestCase {
    func testCardsKeepEveryValueThroughModuleState() throws {
        let reference = PullRequestReference(owner: "Example", repository: "Desktop", number: 27)
        let cards = [
            PullRequestSnapshot(
                reference: reference, title: "Synthetic change", isViewerAuthor: true, reviewDecision: "APPROVED",
                createdAt: Date(timeIntervalSinceReferenceDate: 799_000_000.5),
                fetchedAt: Date(timeIntervalSinceReferenceDate: 800_000_000.987654),
                observedStateSince: Date(timeIntervalSinceReferenceDate: 799_500_000.25),
                details: PullRequestDetails(
                    checks: [CheckSummary(name: "build", state: "SUCCESS")],
                    fetchedAt: Date(timeIntervalSinceReferenceDate: 800_000_001.75)))
        ]
        let state = try GitHubModuleState(pullRequests: cards).moduleState
        XCTAssertEqual(state.version, GitHubModuleState.version)
        XCTAssertEqual(try GitHubModuleState(state).pullRequests, cards, "Dates keep their full precision")
    }

    func testAPinCarriesItsReferenceWithItsSpelling() throws {
        let reference = PullRequestReference(owner: "Example", repository: "Desktop", number: 27)
        let pin = try reference.modulePin
        XCTAssertEqual(pin.itemID, "github.com/example/desktop/27")
        XCTAssertEqual(PullRequestReference(pin: pin)?.owner, "Example")
        XCTAssertNil(PullRequestReference(pin: ModulePin(itemID: pin.itemID)), "A pin without its reference")
        let other = try PullRequestReference(owner: "acme", repository: "lib", number: 11).modulePin
        XCTAssertNil(PullRequestReference(pin: ModulePin(itemID: pin.itemID, data: other.data)), "Another item's data")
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
