import Foundation
import StowExtensionSDK

/// An optional example module: synthetic cards, as many as its setting asks, with no network access or saved data.
public struct SyntheticModule: StowModule {
    public static let id = "org.stow.sample-cards"
    public static let sectionID = "org.stow.sample-cards.items"
    public static let defaultItemCount = 3
    public static let itemCounts = 0...20

    public init() {}

    public let descriptor = AccessoryDescriptor(id: id, name: "Sample cards", apiVersion: 2, supportedSlots: [])
    public let manifest = ModuleManifest(
        enableTitle: "Show sample cards",
        refresh: RefreshPolicy(intervalSeconds: 3_600, timeoutSeconds: 10, onActivation: false),
        sections: [ModuleSectionSpec(id: sectionID, title: "Sample cards", emptyText: "No sample cards.")],
        settings: [
            ModuleSettingSpec(
                id: "itemCount", title: "Cards", kind: .number(range: itemCounts, default: defaultItemCount))
        ])

    public func refresh(_ request: ModuleRequest) async throws -> ModuleRefreshResult {
        ModuleRefreshResult(
            revision: request.revision, state: request.state, board: try await render(request),
            refreshedAt: request.requestedAt)
    }

    public func render(_ request: ModuleRequest) async throws -> ModuleBoard {
        let tones: [ModuleTone] = [.success, .pending, .neutral, .failure]
        let cards = (0..<Self.itemCount(in: request.configuration)).map { index in
            let number = index + 1
            return ModuleCard(
                id: "sample-\(number)", sectionID: Self.sectionID,
                eyebrow: [TextRun("sample"), TextRun("/cards", style: .accent), TextRun(" #\(number)", style: .muted)],
                title: "Synthetic item \(number)", status: StatusLine(headline: "Synthetic", tone: tones[index % 4]),
                indicator: Indicator(label: "No network"), accentKey: "sample/cards",
                summary: "Synthetic item \(number)", actions: CardActions(pin: false, dismiss: false, addNote: false))
        }
        return ModuleBoard(cards: cards)
    }

    /// The configured count, held to `itemCounts`; anything unreadable is the default.
    public static func itemCount(in configuration: JSONValue) -> Int {
        guard case .object(let object) = configuration, case .number(let count)? = object["itemCount"],
            count.isFinite
        else { return defaultItemCount }
        return Int(min(Double(itemCounts.upperBound), max(Double(itemCounts.lowerBound), count)))
    }
}
