import Foundation
import StowCore
import XCTest

@testable import StowGitHub

@MainActor
final class ReconciliationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private func snapshot(_ state: String = "OPEN") -> PullRequestSnapshot {
        .init(
            reference: .init(owner: "sample", repository: "synthetic", number: 1), title: "Last good title",
            isViewerAuthor: true, state: state, isDraft: false, fetchedAt: now,
            observedStateSince: now.addingTimeInterval(-500))
    }

    func testTerminalCardsLeaveWhenTheirKeepTimeEnds() {
        let seenAt = now.addingTimeInterval(120)
        for keepTime in TerminalCardKeepTime.allCases {
            for state in ["MERGED", "CLOSED"] {
                let label = "\(state) kept \(keepTime)"
                let open = reconcileSnapshots(previous: [], incoming: [snapshot()], pins: [], now: now)
                let seen = reconcileSnapshots(
                    previous: open, incoming: [snapshot(state)], pins: [], now: seenAt, keepTime: keepTime)
                guard keepTime != .dontKeep else {
                    XCTAssertTrue(seen.isEmpty, label)
                    continue
                }
                XCTAssertEqual(seen.map(\.state), [state], label)
                XCTAssertEqual(seen.first?.terminalObservedAt, seenAt, label)
                XCTAssertEqual(seen.first?.observedStateSince, seenAt, label)
                let justBefore = seenAt.addingTimeInterval(keepTime.interval - 1)
                let kept = reconcileSnapshots(
                    previous: seen, incoming: [snapshot(state)], pins: [], now: justBefore, keepTime: keepTime)
                XCTAssertEqual(kept.first?.terminalObservedAt, seenAt, label)
                let ended = seenAt.addingTimeInterval(keepTime.interval)
                XCTAssertTrue(
                    reconcileSnapshots(
                        previous: kept, incoming: [snapshot(state)], pins: [], now: ended, keepTime: keepTime
                    ).isEmpty, label)
            }
        }
        XCTAssertEqual(TerminalCardKeepTime.default, .day)
        XCTAssertEqual(TerminalCardKeepTime.hour.interval, 3_600)
        XCTAssertEqual(TerminalCardKeepTime.day.interval, 86_400)
        XCTAssertEqual(TerminalCardKeepTime.week.interval, 604_800)
    }

    func testPreservedStaleTerminalCardKeepsItsStateAndExpiresOnTime() {
        var seen = snapshot("MERGED")
        seen.terminalObservedAt = now
        var unavailable = snapshot()
        unavailable.isUnavailable = true
        for incoming in [[], [unavailable]] {
            let kept = reconcileSnapshots(
                previous: [seen], incoming: incoming, pins: [], now: now.addingTimeInterval(3_599), keepTime: .hour)
            XCTAssertEqual(kept.map(\.state), ["MERGED"])
            XCTAssertEqual(kept.first?.isStale, true)
            XCTAssertEqual(kept.first?.terminalObservedAt, now)
            XCTAssertTrue(
                reconcileSnapshots(
                    previous: [seen], incoming: incoming, pins: [], now: now.addingTimeInterval(3_600), keepTime: .hour
                ).isEmpty)
        }
        // An open card a refresh misses stays open and stale; it is never taken for merged.
        let open = reconcileSnapshots(previous: [snapshot()], incoming: [], pins: [], now: now, keepTime: .dontKeep)
        XCTAssertEqual(open.map(\.state), ["OPEN"])
        XCTAssertNil(open.first?.terminalObservedAt)
    }

    func testOneRefreshResultAppliedTwiceNeitherMovesNorDropsACard() {
        let open = reconcileSnapshots(previous: [], incoming: [snapshot()], pins: [], now: now)
        let seenAt = now.addingTimeInterval(120)
        for keepTime in TerminalCardKeepTime.allCases {
            let first = reconcileSnapshots(
                previous: open, incoming: [snapshot("MERGED")], pins: [], now: seenAt, keepTime: keepTime)
            let again = reconcileSnapshots(
                previous: first, incoming: [snapshot("MERGED")], pins: [], now: seenAt, keepTime: keepTime)
            XCTAssertEqual(again, first, "\(keepTime)")
            XCTAssertEqual(again.isEmpty, keepTime == .dontKeep, "\(keepTime)")
        }
    }

    func testPinnedTerminalCardNeverExpiresUntilUnpinned() {
        let pins = [snapshot().reference]
        for keepTime in TerminalCardKeepTime.allCases {
            var cards = reconcileSnapshots(
                previous: [], incoming: [snapshot("MERGED")], pins: pins, now: now, keepTime: keepTime)
            for later in [3_600.0, 86_400, 604_800, 6_048_000] {
                cards = reconcileSnapshots(
                    previous: cards, incoming: [snapshot("MERGED")], pins: pins, now: now.addingTimeInterval(later),
                    keepTime: keepTime)
                XCTAssertEqual(cards.count, 1, "\(keepTime)")
                XCTAssertEqual(cards.first?.terminalObservedAt, now, "\(keepTime)")
            }
            XCTAssertTrue(
                reconcileSnapshots(
                    previous: cards, incoming: [snapshot("MERGED")], pins: [], now: now.addingTimeInterval(6_048_000),
                    keepTime: keepTime
                ).isEmpty, "\(keepTime)")
        }
    }

    func testDroppingExpiredTerminalCardsKeepsOpenPinnedAndUnobservedCards() {
        var merged = snapshot("MERGED")
        merged.terminalObservedAt = now
        var pinned = merged
        pinned.reference = .init(owner: "sample", repository: "synthetic", number: 2)
        var unobserved = snapshot("CLOSED")
        unobserved.reference = .init(owner: "sample", repository: "synthetic", number: 3)
        var open = snapshot()
        open.reference = .init(owner: "sample", repository: "synthetic", number: 4)
        let cards = [merged, pinned, unobserved, open]
        let later = now.addingTimeInterval(3_600)
        XCTAssertEqual(
            droppingExpiredTerminalCards(cards, pins: [pinned.reference], keepTime: .day, now: later).map(\.id),
            cards.map(\.id))
        XCTAssertEqual(
            droppingExpiredTerminalCards(cards, pins: [pinned.reference], keepTime: .hour, now: later).map(\.id),
            [pinned.id, unobserved.id, open.id])
    }

    func testPinnedTerminalRetainedAndReopenedClearsTerminalDate() {
        var old = snapshot("CLOSED")
        old.terminalObservedAt = now.addingTimeInterval(-200_000)
        let retained = reconcileSnapshots(previous: [old], incoming: [], pins: [old.reference], now: now)
        XCTAssertEqual(retained.count, 1)
        XCTAssertEqual(retained.first?.terminalObservedAt, old.terminalObservedAt)
        let reopened = reconcileSnapshots(previous: [old], incoming: [snapshot()], pins: [], now: now)
        XCTAssertNil(reopened.first?.terminalObservedAt)
        XCTAssertEqual(reopened.first?.observedStateSince, now)
    }

    func testMissingAndUnavailablePreserveLastGoodContent() {
        var old = snapshot()
        old.details = .init(latestComment: "Synthetic comment", fetchedAt: now)
        let missing = reconcileSnapshots(previous: [old], incoming: [], pins: [], now: now)
        XCTAssertEqual(missing.first?.title, old.title)
        XCTAssertEqual(missing.first?.details, old.details)
        XCTAssertEqual(missing.first?.isStale, true)
        XCTAssertEqual(missing.first?.observedStateSince, old.observedStateSince)
        var unavailable = snapshot()
        unavailable.title = "Unavailable placeholder"
        unavailable.isUnavailable = true
        unavailable.fetchedAt = now.addingTimeInterval(60)
        let result = reconcileSnapshots(
            previous: [old], incoming: [unavailable], pins: [], now: now.addingTimeInterval(60))
        XCTAssertEqual(result.first?.title, old.title)
        XCTAssertEqual(result.first?.details, old.details)
        XCTAssertEqual(result.first?.isUnavailable, true)
        XCTAssertEqual(result.first?.isStale, true)
        XCTAssertEqual(result.first?.observedStateSince, now.addingTimeInterval(60))
    }

    func testOnlyMeaningfulClassificationChangesResetObservedAge() {
        let old = snapshot()
        var renamed = old
        renamed.title = "New synthetic title"
        renamed.updatedAt = now
        renamed.fetchedAt = now
        var result = reconcileSnapshots(previous: [old], incoming: [renamed], pins: [], now: now)
        XCTAssertEqual(result.first?.observedStateSince, old.observedStateSince)
        renamed.checksState = "FAILURE"
        result = reconcileSnapshots(previous: [old], incoming: [renamed], pins: [], now: now)
        XCTAssertEqual(result.first?.observedStateSince, now)
        var secondFailure = renamed
        secondFailure.title = "Still failed"
        result = reconcileSnapshots(
            previous: result, incoming: [secondFailure], pins: [], now: now.addingTimeInterval(100))
        XCTAssertEqual(result.first?.observedStateSince, now)
    }

    func testProviderTerminalTimestampCannotInventObservationAndDuplicateIDsAreSafe() {
        var incoming = snapshot("CLOSED")
        incoming.terminalObservedAt = now.addingTimeInterval(-500_000)
        for (previous, pins) in [([snapshot()], []), ([], [incoming.reference])] {
            let result = reconcileSnapshots(previous: previous, incoming: [incoming, incoming], pins: pins, now: now)
            XCTAssertEqual(result.count, 1)
            XCTAssertEqual(result.first?.terminalObservedAt, now)
        }
    }

    func testAnExpiredCardNeverComesBackFromTheSameResult() {
        let open = reconcileSnapshots(previous: [], incoming: [snapshot()], pins: [], now: now)
        let seen = reconcileSnapshots(previous: open, incoming: [snapshot("MERGED")], pins: [], now: now)
        XCTAssertEqual(seen.first?.terminalObservedAt, now)
        // A result that lands as the day ends, applied twice by two callers that joined one refresh.
        let dayEnds = now.addingTimeInterval(TerminalCardKeepTime.day.interval)
        let first = reconcileSnapshots(previous: seen, incoming: [snapshot("MERGED")], pins: [], now: dayEnds)
        XCTAssertTrue(first.isEmpty)
        let again = reconcileSnapshots(previous: first, incoming: [snapshot("MERGED")], pins: [], now: dayEnds)
        XCTAssertTrue(again.isEmpty)
        // A merged card no list holds, and nothing on the board knew, never shows.
        XCTAssertTrue(reconcileSnapshots(previous: [], incoming: [snapshot("CLOSED")], pins: [], now: now).isEmpty)
    }

    func testAShorterKeepTimeChosenDuringARefreshHolds() {
        let open = reconcileSnapshots(previous: [], incoming: [snapshot()], pins: [], now: now)
        let seen = reconcileSnapshots(previous: open, incoming: [snapshot("MERGED")], pins: [], now: now)
        // A refresh starts with the card on the board; while it runs, the keep time drops to an hour.
        let inFlight = [snapshot("MERGED")]
        let later = now.addingTimeInterval(2 * 3_600)
        let pruned = droppingExpiredTerminalCards(seen, pins: [], keepTime: .hour, now: later)
        XCTAssertTrue(pruned.isEmpty)
        let landed = reconcileSnapshots(previous: pruned, incoming: inFlight, pins: [], now: later, keepTime: .hour)
        XCTAssertTrue(landed.isEmpty, "Choosing a longer time again brings nothing back")
        XCTAssertTrue(
            reconcileSnapshots(previous: pruned, incoming: inFlight, pins: [], now: later, keepTime: .week).isEmpty)
    }
}
