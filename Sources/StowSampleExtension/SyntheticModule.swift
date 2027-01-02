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
        summary: "Made-up cards in a section of their own, to see how a module looks. Uses no network.",
        symbol: "square.on.square",
        refresh: RefreshPolicy(intervalSeconds: 3_600, timeoutSeconds: 10, onActivation: false),
        sections: [ModuleSectionSpec(id: sectionID, title: "Sample cards", emptyText: "No sample cards.")],
        settings: [
            ModuleSettingSpec(
                id: "itemCount", title: "Cards", kind: .number(range: itemCounts, default: defaultItemCount))
        ])

    public func refresh(_ request: ModuleRequest) async throws -> ModuleRefreshResult {
        ModuleRefreshResult(
            revision: request.revision, data: request.data, refreshedAt: request.requestedAt)
    }

    public func render(_ request: ModuleRequest) throws -> ModuleBoard {
        let tones: [ModuleTone] = [.success, .pending, .neutral, .failure]
        let cards = (0..<itemCount(in: request)).map { index in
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

    private func itemCount(in request: ModuleRequest) -> Int {
        guard case .number(let count) = setting("itemCount", in: request) else { return Self.defaultItemCount }
        return Int(count)
    }
}
