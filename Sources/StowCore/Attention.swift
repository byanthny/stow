import Foundation

public enum AttentionSection: String, Codable, Equatable, Sendable {
    case needsYou
    case waiting
    case watching
}

/// Why a card sits where it does, in the words the card shows.
public enum AttentionReason: String, CaseIterable, Sendable {
    case readyToMerge = "Ready to merge"
    case checksFailing = "Checks failing"
    case resolveConflicts = "Resolve conflicts"
    case changesRequested = "Changes requested"
    case closed = "Closed"
    case reviewRequested = "Review requested"
    case reviewRequired = "Review required"
    case waitingForReview = "Waiting for review"
    case checksPending = "Checks pending"
    case behindBaseBranch = "Behind base branch"
    case draft = "Draft"
    case watching = "Watching"
    case merged = "Merged"
    case unavailable = "Unavailable"
    case readinessUnknown = "Readiness unknown"

    /// How the status reads at a glance, close to GitHub's colors.
    public var tone: AttentionTone {
        switch self {
        case .readyToMerge: .success
        case .checksFailing, .resolveConflicts, .changesRequested, .closed: .failure
        case .reviewRequested, .reviewRequired, .waitingForReview, .checksPending, .behindBaseBranch: .pending
        case .draft, .watching, .merged, .unavailable, .readinessUnknown: .neutral
        }
    }

    /// A status about the checks, which a card shows on its checks line.
    public var isAboutChecks: Bool { self == .checksFailing || self == .checksPending }

    /// A status about review, which a pending review only repeats.
    public var isAboutReview: Bool {
        switch self {
        case .changesRequested, .reviewRequired, .reviewRequested, .waitingForReview: true
        default: false
        }
    }
}

public struct AttentionClassification: Equatable, Sendable {
    public var section: AttentionSection
    public var reason: AttentionReason
    public init(section: AttentionSection, reason: AttentionReason) {
        self.section = section
        self.reason = reason
    }

    /// How the status reads at a glance, close to GitHub's colors.
    public var tone: AttentionTone { reason.tone }
}

/// A status color: green success, red failure, amber pending, and muted for everything else.
public enum AttentionTone: String, Equatable, Sendable {
    case success, failure, pending, neutral
}

/// A pull request's review decision, from GitHub's value.
public enum ReviewDecision: Equatable, Sendable {
    case approved, changesRequested, reviewRequired

    /// Nil for a value Stow doesn't know.
    public init?(githubValue: String) {
        switch githubValue {
        case "APPROVED": self = .approved
        case "CHANGES_REQUESTED": self = .changesRequested
        case "REVIEW_REQUIRED": self = .reviewRequired
        default: return nil
        }
    }
}

/// The checks line on a pull request card: what it says, and its tone when it has an icon.
public struct ChecksStatus: Equatable, Sendable {
    public var label: String
    /// Nil when there are no checks or they're unknown, so no icon shows.
    public var tone: AttentionTone?
}

extension PullRequestSnapshot {
    public var checksStatus: ChecksStatus {
        switch checksState {
        case "SUCCESS": ChecksStatus(label: "Checks passed", tone: .success)
        case "FAILURE", "ERROR": ChecksStatus(label: "Checks failing", tone: .failure)
        case "PENDING", "EXPECTED": ChecksStatus(label: "Checks running", tone: .pending)
        default: ChecksStatus(label: checksKnown && checksState == nil ? "No checks" : "Checks unknown", tone: nil)
        }
    }

    /// The review decision, or nil when there is none or Stow doesn't know it.
    public var review: ReviewDecision? { reviewDecision.flatMap(ReviewDecision.init(githubValue:)) }

    /// Merged or closed, as last observed.
    public var isTerminal: Bool { state == "MERGED" || state == "CLOSED" }

    /// Merged, as last observed. A merge can't be undone, so a stale card that was seen merged still is.
    public var isMerged: Bool { state == "MERGED" }

    /// Open and approved on fresh data. A stale or unavailable approval doesn't count.
    public var isApproved: Bool { state == "OPEN" && review == .approved && !isStale && !isUnavailable }

    /// Display only: approved, or open and fresh with no review decision but an approval and no requested changes.
    public var showsApprovedOutline: Bool {
        if isApproved { return true }
        guard state == "OPEN", reviewDecision == nil, !isStale, !isUnavailable, let states = latestReviewStates else {
            return false
        }
        return states.contains("APPROVED") && !states.contains("CHANGES_REQUESTED")
    }

    /// Open, fresh, and committed to after your latest review. False when either date is unknown.
    public var isUpdatedSinceViewerReview: Bool {
        guard state == "OPEN", !isStale, !isUnavailable, let review = viewerLatestReviewAt, let commit = newestCommitAt
        else { return false }
        return commit > review
    }
}

/// What a card says about a pull request: its state on one line, and its checks, always, on the line below.
public struct CardStatus: Equatable, Sendable {
    /// The state that matters most, in its tone's color. Nil when only the checks have something to say.
    public var headline: String?
    public var tone: AttentionTone
    /// Further facts beside the headline, never repeating it.
    public var notes: [String]
    public var checks: ChecksStatus
}

extension PullRequestSnapshot {
    /// The card's two lines. Checks always sit on their own line, so a status about checks moves there and the
    /// state line shows the review instead.
    public func cardStatus(under classification: AttentionClassification) -> CardStatus {
        let reason = classification.reason
        var review: (text: String, tone: AttentionTone)? = reviewDecision.map { decision in
            switch ReviewDecision(githubValue: decision) {
            case .approved: ("Approved", .success)
            case .changesRequested: ("Changes requested", .failure)
            case .reviewRequired, nil: ("Review pending", .pending)
            }
        }
        if review == nil, showsApprovedOutline { review = ("Approved", .success) }
        var status = CardStatus(headline: nil, tone: .neutral, notes: [], checks: checksStatus)
        if isUpdatedSinceViewerReview { status.notes.append("Updated since your review") }
        // A status about checks, or a watched card, shows the review on the state line.
        if reason.isAboutChecks || reason == .watching {
            status.headline = review?.text
            status.tone = review?.tone ?? .neutral
        } else {
            status.headline = reason.rawValue
            status.tone = classification.tone
            let repeats = review?.text == reason.rawValue || (reason.isAboutReview && review?.text == "Review pending")
            if let review, !repeats { status.notes.append(review.text) }
        }
        if mergeStateStatus == "BEHIND", reason != .behindBaseBranch { status.notes.append("Behind base") }
        return status
    }
}

/// One check's outcome from its GitHub state. Skipped and neutral checks are muted, not passed.
public enum CheckOutcome: Equatable, Sendable {
    case success, failure, pending, neutral, unknown

    public init(githubState state: String) {
        switch state {
        case "SUCCESS": self = .success
        case "FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE": self = .failure
        case "PENDING", "EXPECTED", "QUEUED", "IN_PROGRESS", "WAITING", "REQUESTED": self = .pending
        case "NEUTRAL", "SKIPPED": self = .neutral
        default: self = .unknown
        }
    }

    public var tone: AttentionTone {
        switch self {
        case .success: .success
        case .failure: .failure
        case .pending: .pending
        case .neutral, .unknown: .neutral
        }
    }

    /// The SF Symbol name shown beside the check.
    public var symbol: String {
        switch self {
        case .success: "checkmark.circle"
        case .failure: "xmark.circle"
        case .pending: "clock"
        case .neutral: "minus.circle"
        case .unknown: "questionmark.circle"
        }
    }

    public var isPassing: Bool { self == .success }

    /// Failing, running, or unknown checks, which are kept first when a long list is cut.
    public var mayNeedAttention: Bool { self == .failure || self == .pending || self == .unknown }
}

extension CheckSummary {
    public var outcome: CheckOutcome { CheckOutcome(githubState: state) }
}

/// Classifies only observed facts. Unknown or incomplete readiness never means ready.
public func classify(_ snapshot: PullRequestSnapshot, isPinned: Bool = false) -> AttentionClassification {
    func waiting(_ reason: AttentionReason) -> AttentionClassification { .init(section: .waiting, reason: reason) }
    func needs(_ reason: AttentionReason) -> AttentionClassification { .init(section: .needsYou, reason: reason) }
    if snapshot.isTerminal { return waiting(snapshot.isMerged ? .merged : .closed) }
    if snapshot.isViewerAuthor == true, snapshot.isDraft == true { return waiting(.draft) }
    if snapshot.isUnavailable { return waiting(.unavailable) }
    guard snapshot.state == "OPEN" else { return waiting(.readinessUnknown) }
    guard snapshot.isViewerAuthor == true else {
        if snapshot.hasDirectReviewRequest == true { return needs(.reviewRequested) }
        let watched = isPinned || snapshot.isReviewedByViewer == true
        return watched ? .init(section: .watching, reason: .watching) : waiting(.waitingForReview)
    }
    if snapshot.mergeable == "CONFLICTING" || snapshot.mergeStateStatus == "DIRTY" {
        return needs(.resolveConflicts)
    }
    if snapshot.review == .changesRequested { return needs(.changesRequested) }
    if snapshot.checksState == "FAILURE" || snapshot.checksState == "ERROR" { return needs(.checksFailing) }
    if !snapshot.isStale, !snapshot.isUnavailable, snapshot.isDraft == false, snapshot.readinessIsComplete,
        snapshot.mergeable == "MERGEABLE", snapshot.mergeStateStatus == "CLEAN",
        snapshot.checksKnown, snapshot.checksState == nil || snapshot.checksState == "SUCCESS",
        snapshot.reviewDecision == nil || snapshot.review == .approved
    {
        return needs(.readyToMerge)
    }
    // Being behind the base branch matters only once nothing else is pending.
    if snapshot.checksState == "PENDING" || snapshot.checksState == "EXPECTED" { return waiting(.checksPending) }
    if snapshot.review == .reviewRequired { return waiting(.reviewRequired) }
    if snapshot.mergeStateStatus == "BEHIND" { return waiting(.behindBaseBranch) }
    return waiting(.readinessUnknown)
}
