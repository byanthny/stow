import Foundation
import StowExtensionSDK
import Testing

@Suite struct ModuleContractTests {
    private func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    private let card = ModuleCard(
        id: "item-1", sectionID: "inbox", eyebrow: [TextRun("acme"), TextRun("/app", style: .accent)],
        title: "Synthetic item", link: "https://example.com/1", status: StatusLine(headline: "Ready", tone: .success),
        indicator: Indicator(label: "2 checks", tone: .pending), timestamp: Timestamp("Active", Date(timeIntervalSince1970: 10)),
        outline: .done, accentKey: "acme/app", facetValues: ["owner": "acme"], summary: "app: Synthetic item",
        facts: [Timestamp("Opened", Date(timeIntervalSince1970: 5))], hasDetails: true,
        links: [CardLink(title: "Spec", url: "https://example.com/spec")])

    @Test func everyValueRoundTripsThroughJSON() throws {
        let board = ModuleBoard(cards: [card], banners: [ModuleBanner("Synthetic", tone: .failure)], wantsRefresh: true)
        #expect(try roundTrip(board) == board)
        let request = ModuleRequest(
            instanceID: UUID(), revision: 3, requestedAt: Date(timeIntervalSince1970: 1),
            configuration: .object(["count": .number(2)]), state: ModuleState(version: 2, data: .array([.null])),
            pins: [ModulePin(itemID: "item-1", data: .string("x"))], facetSelections: ["owner": ["acme"]],
            expectedIdentity: ModuleIdentity(account: "synthetic"), isStale: true)
        #expect(try roundTrip(request) == request)
        let result = ModuleRefreshResult(
            revision: 3, state: .init(), identity: .init(account: "synthetic"), board: board, isComplete: false,
            warning: "Partial", refreshedAt: Date(timeIntervalSince1970: 2))
        #expect(try roundTrip(result) == result)
        let manifest = ModuleManifest(
            enableTitle: "Show items", sections: [ModuleSectionSpec(id: "inbox", title: "Inbox", raisesAttention: true)],
            facets: [ModuleFacetSpec(id: "owner", title: "Organizations", noun: "organization")],
            settings: [
                ModuleSettingSpec(id: "count", title: "Items", kind: .number(range: 0...20, default: 3)),
                ModuleSettingSpec(id: "path", title: "Tool", kind: .path, isMachineLocal: true),
                ModuleSettingSpec(id: "mode", title: "Mode", kind: .choice(options: ["a", "b"], default: "a")),
            ],
            linkPatterns: [ModuleLinkPattern(host: "example.com", pathPattern: "^/items/[0-9]+$")],
            reportsIdentity: true, hasDetails: true)
        #expect(try roundTrip(manifest) == manifest)
        let details = ModuleDetails(
            blocks: [DetailBlock(title: "Checks", rows: [DetailRow(label: "build", value: "passed", tone: .success)])],
            isComplete: false, fetchedAt: Date(timeIntervalSince1970: 4))
        #expect(try roundTrip(details) == details)
        #expect(try roundTrip(ModuleError.identityMismatch(.init(account: "other"))) == .identityMismatch(.init(account: "other")))
    }

    @Test func unknownKeysAreIgnored() throws {
        var object = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(card)) as? [String: Any])
        object["fromAFutureVersion"] = ["anything": true]
        let decoded = try JSONDecoder().decode(ModuleCard.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded == card)
    }

    @Test func identitiesMatchIgnoringCase() {
        #expect(ModuleIdentity(account: "Synthetic").matches(.init(account: "synthetic")))
        #expect(!ModuleIdentity(account: "synthetic").matches(.init(account: "other")))
    }
}
