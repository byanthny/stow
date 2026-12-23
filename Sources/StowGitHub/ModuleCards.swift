import Foundation
import StowCore
import StowExtensionSDK

extension PullRequestReference {
    /// The key cards of one repository share for their accent color.
    var accentKey: String { "\(owner)/\(repository)".lowercased() }
}

extension PullRequestSnapshot {
    /// The pull request as a card. Its badge counts what others than `viewer` said.
    public func moduleCard(isPinned: Bool, viewer: String? = nil) -> ModuleCard {
        let classification = classify(self, isPinned: isPinned)
        let status = cardStatus(under: classification)
        let section =
            isTerminal && !isPinned
            ? GitHubModuleID.merged
            : classification.section == .watching ? watchingSectionID : classification.section.rawValue
        let title = (title.isEmpty ? reference.displayName : title).fitting(utf8: 1_024)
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
            status: StatusLine(headline: status.headline, tone: status.tone, notes: status.notes),
            indicator: Indicator(label: status.checks.label, tone: status.checks.tone),
            timestamp: updatedAt.map { Timestamp("Active", $0) }, isStale: isStale || isUnavailable,
            badge: reviewBadge(viewer: viewer), outline: showsApprovedOutline ? .success : isMerged ? .done : nil,
            accentKey: reference.accentKey,
            facetValues: [
                BoardFacet.owner: reference.owner, BoardFacet.repository: "\(reference.owner)/\(reference.repository)",
            ],
            summary: "\(reference.repository): \(title)", facts: facts, hasDetails: true,
            details: details?.moduleDetails, pinData: reference.modulePin.data)
    }

    /// The badge for fresh, known review activity. Unknown or stale activity has none, never 0.
    func reviewBadge(viewer: String?) -> CardBadge? {
        guard let reviewActivity, !isStale, !isUnavailable else { return nil }
        let unresolved = reviewActivity.threads.filter { !$0.isResolved }.count
        let additions = reviewActivity.threads.compactMap { thread -> Date? in
            if let author = thread.lastCommentAuthor, let viewer, author.caseInsensitiveCompare(viewer) == .orderedSame
            {
                return nil
            }
            return thread.lastCommentAt
        }
        return CardBadge(
            count: unresolved, label: "\(unresolved) unresolved \(unresolved == 1 ? "conversation" : "conversations")",
            additions: additions, additionNoun: "comment")
    }
}

extension PullRequestDetails {
    /// The checks, reviews, conversations, latest comment and recent commits as detail blocks.
    var moduleDetails: ModuleDetails {
        func words(_ state: String) -> String {
            state.lowercased().replacingOccurrences(of: "_", with: " ").fitting(utf8: 256)
        }
        var blocks = [
            DetailBlock(
                rows: checks.map { check in
                    DetailRow(
                        label: check.name.fitting(utf8: 1_024), value: words(check.state),
                        url: check.url.flatMap { WebLink($0.absoluteString) }?.url.absoluteString,
                        mark: check.outcome.mark)
                }),
            DetailBlock(
                rows: reviews.map { DetailRow(label: "\($0.author): \(words($0.state))".fitting(utf8: 1_024)) }),
        ]
        if let count = unresolvedThreadCount {
            blocks.append(
                DetailBlock(rows: [DetailRow(label: "\(count) unresolved \(count == 1 ? "thread" : "threads")")]))
        }
        if let latestComment {
            blocks.append(
                DetailBlock(
                    quote: DetailQuote(
                        latestComment.fitting(utf8: 8_192), author: latestCommentAuthor, date: latestCommentAt)))
        }
        if let commits {
            blocks.append(
                DetailBlock(
                    title: "Recent commits",
                    rows: commits.map { DetailRow(label: $0.headline.fitting(utf8: 1_024), date: $0.committedAt) }))
        }
        return ModuleDetails(
            blocks: blocks.filter { !$0.rows.isEmpty || $0.quote != nil }, isComplete: isComplete, fetchedAt: fetchedAt)
    }
}
