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
        indicator: Indicator(label: "2 checks", tone: .pending),
        timestamp: Timestamp("Active", Date(timeIntervalSince1970: 10)),
        outline: .done, accentKey: "acme/app", facetValues: ["owner": "acme"], summary: "app: Synthetic item",
        facts: [Timestamp("Opened", Date(timeIntervalSince1970: 5))], hasDetails: true,
        details: ModuleDetails(
            blocks: [
                DetailBlock(
                    title: "Checks",
                    rows: [DetailRow(label: "build", value: "passed", url: "https://example.com/build", mark: .success)]
                ),
                DetailBlock(quote: DetailQuote("Synthetic", author: "reviewer", date: Date(timeIntervalSince1970: 3))),
            ], isComplete: false, fetchedAt: Date(timeIntervalSince1970: 4)),
        links: [CardLink(title: "Spec", url: "https://example.com/spec")], pinData: .object(["number": .number(1)]))
    private let data = ModuleData(state: ModuleState(version: 2, data: .array([.null])), memory: .string("memory"))

    @Test func everyValueRoundTripsThroughJSON() throws {
        var badged = card
        badged.badge = CardBadge(
            count: 2, label: "2 open", additions: [Date(timeIntervalSince1970: 6)], additionNoun: "comment")
        let board = ModuleBoard(
            cards: [badged], banners: [ModuleBanner("Synthetic", tone: .failure)], wantsRefresh: true)
        #expect(try roundTrip(board) == board)
        let request = ModuleRequest(
            instanceID: UUID(), revision: 3, requestedAt: Date(timeIntervalSince1970: 1),
            configuration: .object(["count": .number(2)]), data: data,
            pins: [ModulePin(itemID: "item-1", data: .string("x"))], facetSelections: ["owner": ["acme"]],
            expectedIdentity: ModuleIdentity(account: "synthetic"), isStale: true)
        #expect(try roundTrip(request) == request)
        let result = ModuleRefreshResult(
            revision: 3, data: data, identity: .init(account: "synthetic"), isComplete: false, warning: "Partial",
            refreshedAt: Date(timeIntervalSince1970: 2))
        #expect(try roundTrip(result) == result)
        let manifest = ModuleManifest(
            enableTitle: "Show items", itemNoun: "item",
            sections: [ModuleSectionSpec(id: "inbox", title: "Inbox", raisesAttention: true)],
            facets: [ModuleFacetSpec(id: "owner", title: "Organizations", noun: "organization")],
            settings: [
                ModuleSettingSpec(id: "count", title: "Items", kind: .number(range: 0...20, default: 3)),
                ModuleSettingSpec(id: "path", title: "Tool", kind: .path, isMachineLocal: true),
                ModuleSettingSpec(id: "mode", title: "Mode", kind: .choice(options: ["a", "b"], default: "a")),
            ],
            linkPatterns: [ModuleLinkPattern(host: "example.com", pathPattern: "^/items/[0-9]+$")],
            reportsIdentity: true, hasDetails: true)
        #expect(try roundTrip(manifest) == manifest)
        let details = ModuleDetailsRequest(
            instanceID: UUID(), itemID: "item-1", configuration: .object(["count": .number(2)]), data: data)
        #expect(try roundTrip(details) == details)
        for change in [ModuleChange.configuration, .pins, .facetSelections, .details(["item-1": .bool(true)])] {
            #expect(try roundTrip(change) == change)
        }
        #expect(
            try roundTrip(ModuleError.identityMismatch(.init(account: "other")))
                == .identityMismatch(.init(account: "other")))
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

    @Test func aSettingFallsBackToItsDefaultAndHoldsNumbersToItsRange() {
        let count = ModuleSettingSpec(id: "count", title: "Count", kind: .number(range: 1...5, default: 2))
        #expect(count.value(in: .object([:])) == .number(2))
        #expect(count.value(in: .object(["count": .number(4)])) == .number(4))
        #expect(count.value(in: .object(["count": .number(1e300)])) == .number(5))
        #expect(count.value(in: .object(["count": .string("many")])) == .number(2))
        #expect(count.accepted(.number(.nan)) == nil)
        let unit = ModuleSettingSpec(id: "unit", title: "Unit", kind: .choice(options: ["C", "F"], default: "C"))
        #expect(unit.value(in: .object(["unit": .string("F")])) == .string("F"))
        #expect(unit.value(in: .object(["unit": .string("K")])) == .string("C"))
        let shows = ModuleSettingSpec(id: "shows", title: "Shows", kind: .toggle(default: true))
        #expect(shows.value(in: .object(["shows": .bool(false)])) == .bool(false))
        #expect(shows.value(in: .null) == .bool(true))
    }

    @Test func aTypeOfAModulesOwnSurvivesItsData() throws {
        struct Reading: Codable, Equatable {
            var name: String
            var values: [Double]
            var readAt: Date
            var isWet: Bool
        }
        let reading = Reading(name: "Synthetic", values: [1, 2.5], readAt: Date(timeIntervalSince1970: 1.5), isWet: true)
        #expect(try JSONValue(encoding: reading).decoded() == reading)
    }
}
