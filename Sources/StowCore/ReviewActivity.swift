import Foundation

/// One review conversation as a refresh saw it: whether it's resolved, and who commented last and when.
public struct ReviewThreadSummary: Codable, Equatable, Sendable {
    public var isResolved: Bool
    /// Nil for a deleted account.
    public var lastCommentAuthor: String?
    public var lastCommentAt: Date?
    public init(isResolved: Bool, lastCommentAuthor: String? = nil, lastCommentAt: Date? = nil) {
        self.isResolved = isResolved
        self.lastCommentAuthor = lastCommentAuthor
        self.lastCommentAt = lastCommentAt
    }
}

/// Every review conversation of a pull request, read with the refresh. Never holds comment text.
public struct ReviewActivity: Codable, Equatable, Sendable {
    /// The most threads a refresh reads; a pull request with more has unknown activity.
    public static let threadLimit = 10
    public var threads: [ReviewThreadSummary]
    public init(threads: [ReviewThreadSummary]) { self.threads = threads }

    public var unresolvedCount: Int { threads.filter { !$0.isResolved }.count }

    /// Threads whose last comment is someone else's and came after `seenAt`. Nothing is new on a card never seen.
    public func newCommentCount(viewer: String?, since seenAt: Date?) -> Int {
        guard let seenAt else { return 0 }
        return threads.filter { thread in
            guard let date = thread.lastCommentAt, date > seenAt else { return false }
            guard let author = thread.lastCommentAuthor, let viewer else { return true }
            return author.caseInsensitiveCompare(viewer) != .orderedSame
        }.count
    }
}

/// What a collapsed card shows about its review conversations.
public struct ReviewBadge: Equatable, Sendable {
    public var unresolved: Int
    public var newComments: Int

    /// What VoiceOver reads, such as "2 unresolved conversations, 1 new comment".
    public var accessibilityLabel: String {
        var parts: [String] = []
        if unresolved > 0 {
            parts.append("\(unresolved) unresolved \(unresolved == 1 ? "conversation" : "conversations")")
        }
        if newComments > 0 { parts.append("\(newComments) new \(newComments == 1 ? "comment" : "comments")") }
        return parts.joined(separator: ", ")
    }
}

extension PullRequestSnapshot {
    /// The badge for fresh, known activity with something to show. Unknown or stale activity shows nothing, never 0.
    public func reviewBadge(viewer: String?, seenAt: Date?) -> ReviewBadge? {
        guard let reviewActivity, !isStale, !isUnavailable else { return nil }
        let badge = ReviewBadge(
            unresolved: reviewActivity.unresolvedCount,
            newComments: reviewActivity.newCommentCount(viewer: viewer, since: seenAt))
        return badge.unresolved > 0 || badge.newComments > 0 ? badge : nil
    }
}
