import Foundation

/// How long an unpinned merged or closed card stays on the board, counted from when Stow first saw it so.
public enum TerminalCardKeepTime: String, Codable, CaseIterable, Sendable {
    case dontKeep, hour, day, week

    public static let `default` = TerminalCardKeepTime.day

    public var interval: TimeInterval {
        switch self {
        case .dontKeep: 0
        case .hour: 60 * 60
        case .day: 24 * 60 * 60
        case .week: 7 * 24 * 60 * 60
        }
    }
}

/// The cards that stay: pinned cards and open ones always, and merged or closed ones until their keep time ends.
public func droppingExpiredTerminalCards(
    _ cards: [PullRequestSnapshot], pins: [PullRequestReference], keepTime: TerminalCardKeepTime, now: Date
) -> [PullRequestSnapshot] {
    let pinnedIDs = Set(pins.map(\.id))
    return cards.filter { card in
        guard card.isTerminal, !pinnedIDs.contains(card.id), let first = card.terminalObservedAt else { return true }
        return now.timeIntervalSince(first) < keepTime.interval
    }
}

/// The cards that stay without the reviewed search: all but unpinned ones it brought that aren't requested of you.
public func droppingReviewedOnlyCards(_ cards: [PullRequestSnapshot], pins: [PullRequestReference])
    -> [PullRequestSnapshot]
{
    let pinnedIDs = Set(pins.map(\.id))
    return cards.filter {
        $0.isReviewedByViewer != true || pinnedIDs.contains($0.id) || $0.hasDirectReviewRequest == true
    }
}

/// Missing results are stale observations, not proof that a pull request has vanished.
public func reconcileSnapshots(
    previous: [PullRequestSnapshot], incoming: [PullRequestSnapshot],
    pins: [PullRequestReference], now: Date, keepTime: TerminalCardKeepTime = .default
) -> [PullRequestSnapshot] {
    let pinnedIDs = Set(pins.map(\.id))
    var previousByID: [String: PullRequestSnapshot] = [:]
    for snapshot in previous { previousByID[snapshot.id] = snapshot }
    var incomingByID: [String: PullRequestSnapshot] = [:]
    var order: [String] = []
    for snapshot in incoming {
        if incomingByID[snapshot.id] == nil { order.append(snapshot.id) }
        incomingByID[snapshot.id] = snapshot
    }
    for snapshot in previous where incomingByID[snapshot.id] == nil && !order.contains(snapshot.id) {
        order.append(snapshot.id)
    }
    let cards = order.compactMap { id -> PullRequestSnapshot? in
        let old = previousByID[id]
        var result: PullRequestSnapshot
        if let fresh = incomingByID[id] {
            // Lists hold only open pull requests, so an unpinned terminal one with no card here is a stale result.
            if old == nil, fresh.isTerminal, !pinnedIDs.contains(id) { return nil }
            if fresh.isUnavailable, var preserved = old {
                preserved.isUnavailable = true
                preserved.markStale()
                preserved.fetchedAt = fresh.fetchedAt
                result = preserved
            } else {
                result = fresh
                // Detailed data is lazily fetched; absence in a list response does not erase it.
                if result.details == nil { result.details = old?.details }
                // A card that couldn't be read keeps its last good review activity, hidden while stale.
                if result.reviewActivity == nil, result.isStale { result.reviewActivity = old?.reviewActivity }
            }
        } else if var preserved = old {
            preserved.markStale()
            result = preserved
        } else {
            return nil
        }
        // A provider timestamp cannot establish when this app first observed a terminal state.
        result.terminalObservedAt = result.isTerminal ? old?.terminalObservedAt ?? now : nil
        let currentClassification = classify(result, isPinned: pinnedIDs.contains(id))
        // Like a pin, the reviewed search never changes when the state was observed.
        var compared = old
        compared?.isReviewedByViewer = result.isReviewedByViewer
        if let compared, classify(compared, isPinned: pinnedIDs.contains(id)) == currentClassification {
            result.observedStateSince = compared.observedStateSince
        } else {
            result.observedStateSince = now
        }
        return result
    }
    return droppingExpiredTerminalCards(cards, pins: pins, keepTime: keepTime, now: now)
}
