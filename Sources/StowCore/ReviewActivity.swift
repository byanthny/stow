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
}
