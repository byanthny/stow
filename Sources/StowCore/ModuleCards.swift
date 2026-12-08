import Foundation
import StowExtensionSDK

/// The GitHub module's ID and its board sections.
public enum GitHubModuleID {
    public static let module = "org.stow.github"
    public static let needsYou = AttentionSection.needsYou.rawValue
    public static let waiting = AttentionSection.waiting.rawValue
    public static let merged = BoardLayout.Section.merged.rawValue
    /// The owner facet's ID.
    public static let owner = "owner"
}

extension ModuleTone {
    public init(_ tone: AttentionTone) {
        switch tone {
        case .success: self = .success
        case .failure: self = .failure
        case .pending: self = .pending
        case .neutral: self = .neutral
        }
    }
}

extension PullRequestReference {
    /// The key cards of one repository share for their accent color.
    public var accentKey: String { "\(owner)/\(repository)".lowercased() }
}

extension PullRequestSnapshot {
    /// The card a pull request shows as a module card, with the same section, lines, outline and facts as today's
    /// pull request card.
    public func moduleCard(isPinned: Bool) -> ModuleCard {
        let classification = classify(self, isPinned: isPinned)
        let status = cardStatus(under: classification)
        let section =
            isTerminal && !isPinned
            ? GitHubModuleID.merged
            : classification.section == .watching ? watchingSectionID : classification.section.rawValue
        let eyebrow: [TextRun] =
            title == reference.displayName
            ? []
            : [
                TextRun(reference.owner), TextRun("/\(reference.repository)", style: .accent),
                TextRun(" #\(reference.number)", style: .muted),
            ]
        var facts: [Timestamp] = []
        if let createdAt { facts.append(Timestamp("Opened", createdAt)) }
        facts.append(Timestamp("State observed", observedStateSince))
        return ModuleCard(
            id: id, sectionID: section, eyebrow: eyebrow, title: title, link: reference.url.absoluteString,
            status: StatusLine(headline: status.headline, tone: ModuleTone(status.tone), notes: status.notes),
            indicator: Indicator(label: status.checks.label, tone: status.checks.tone.map(ModuleTone.init)),
            timestamp: updatedAt.map { Timestamp("Active", $0) }, isStale: isStale || isUnavailable,
            outline: showsApprovedOutline ? .success : isMerged ? .done : nil, accentKey: reference.accentKey,
            facetValues: [GitHubModuleID.owner: reference.owner],
            summary: "\(reference.repository): \(title)", facts: facts, hasDetails: true)
    }
}
