import AppKit
import Foundation
import StowCore
import StowGitHub
import XCTest

@testable import Stow

/// The owner selection on the board: what it hides and never hides, the owner control, grouping by owner, keeping
/// only selected owners on disk, and the notes setting. Synthetic state in temporary folders and a synthetic client.
@MainActor
final class OwnerViewTests: XCTestCase {
    func testSelectionHidesOtherOwnersButNotPinsOrWarnings() async throws {
        let review = card("Acme", "app", 1, "Synthetic acme review", reviewRequested: true)
        let waiting = card("beta", "lib", 2, "Synthetic beta card")
        let pinned = card("beta", "kit", 3, "Synthetic pinned beta card")
        let (store, client) = try await startStore(cards: [review, waiting, pinned]) { $0.pins = [pinned.reference] }
        await store.refresh()
        XCTAssertEqual(store.cards(in: .needsYou).map(\.card.id), [review.id])
        XCTAssertEqual(store.cards(in: .waiting).map(\.card.id), [waiting.id])
        XCTAssertEqual(
            store.cards(in: .watching).map(\.card.id), [pinned.id], "A pinned card from someone else is watched")

        store.setOwnerSelection(OwnerSelection(["acme"]))
        XCTAssertEqual(store.cards(in: .needsYou).map(\.card.id), [review.id], "Owners match ignoring case")
        XCTAssertTrue(store.cards(in: .waiting).isEmpty)
        XCTAssertEqual(
            store.cards(in: .watching).map(\.card.id), [pinned.id], "A pinned card shows whatever the selection")
        XCTAssertTrue(store.showsOwnerControl)
        XCTAssertEqual(
            store.ownerSummaries,
            [
                OwnerSummary(owner: "Acme", cardCount: 1, isSelected: true),
                OwnerSummary(owner: "beta", cardCount: 2, isSelected: false),
            ])
        let saved = await store.flush()
        XCTAssertTrue(saved)
        let persisted = try await StateRepository(url: store.stateURL).load()
        XCTAssertEqual(persisted.ownerSelection.owners, ["acme"])

        // Refreshes still reach every owner's cards, and their warnings show whatever the selection.
        await client.answer(isComplete: false, warning: "Synthetic incomplete-data warning")
        await store.refresh()
        XCTAssertEqual(store.github.message, "Synthetic incomplete-data warning")
        XCTAssertEqual(Set(store.base.pullRequests.map(\.id)), [review.id, waiting.id, pinned.id])
        XCTAssertEqual(store.cards(in: .watching).map(\.card.id), [pinned.id])
        // Dismissing still applies to every card, shown or not.
        store.dismiss(waiting.reference)
        XCTAssertEqual(store.ownerSummaries.map(\.cardCount), [1, 1])
        // Another account still pauses the profile and shows its banner, whatever the selection.
        await client.answer(as: "synthetic-other-account")
        await store.refresh()
        XCTAssertEqual(store.accountMismatch, "synthetic-other-account")
        XCTAssertEqual(store.cards(in: .needsYou).map(\.card.id), [review.id])
    }

    func testClassificationIsUnchangedUnderSelection() async throws {
        func authored(_ owner: String, _ number: Int, _ change: (inout PullRequestSnapshot) -> Void)
            -> PullRequestSnapshot
        {
            var snapshot = card(owner, "app", number, "Synthetic \(owner) change \(number)")
            snapshot.isViewerAuthor = true
            snapshot.isDraft = false
            change(&snapshot)
            return snapshot
        }
        let pinned = card("beta", "kit", 7, "Synthetic pinned beta card")
        let cards = [
            authored("acme", 1) {
                $0.mergeable = "MERGEABLE"
                $0.mergeStateStatus = "CLEAN"
                $0.checksKnown = true
                $0.checksState = "SUCCESS"
                $0.reviewDecision = "APPROVED"
                $0.readinessIsComplete = true
            },
            authored("beta", 2) { $0.reviewDecision = "CHANGES_REQUESTED" },
            authored("acme", 3) { $0.checksState = "FAILURE" },
            authored("beta", 4) { $0.isDraft = true },
            card("acme", "lib", 5, "Synthetic acme review", reviewRequested: true),
            card("beta", "lib", 6, "Synthetic beta card"),
            pinned,
            authored("acme", 8) { $0.state = "MERGED" },
        ]
        let (store, _) = try await startStore(cards: cards) {
            $0.pins = [pinned.reference]
            $0.pullRequests = [whileOpen(cards[7])]
        }
        await store.refresh()
        let sections: [BoardLayout.Section] = [.needsYou, .waiting, .watching, .merged]
        XCTAssertEqual(
            store.cards(in: .watching).map(\.card.id), [pinned.id], "A pinned card from someone else is watched")
        XCTAssertEqual(store.cards(in: .merged).map(\.number), [8])
        var everything: [BoardLayout.Section: [BoardCard]] = [:]
        for section in sections { everything[section] = store.cards(in: section) }
        let listed = sections.flatMap { everything[$0] ?? [] }
        XCTAssertEqual(listed.count, cards.count, "Each card is in exactly one section")
        XCTAssertEqual(Set(listed.map(\.id)).count, cards.count)
        let numbers = everything.mapValues { $0.compactMap(\.number) }
        XCTAssertEqual(numbers, [.needsYou: [1, 2, 3, 5], .waiting: [4, 6], .watching: [7], .merged: [8]])
        let cached = store.base.pullRequests

        for owners in [["acme"], ["BETA"], ["acme", "beta"], ["synthetic-gamma"]] {
            store.setOwnerSelection(OwnerSelection(owners))
            let selection = store.base.ownerSelection
            for section in sections {
                // The same cards in the same order, less other owners' unpinned cards.
                let expected = (everything[section] ?? []).filter {
                    selection.contains($0.owner ?? "") || $0.id == pinned.reference.item
                }
                XCTAssertEqual(store.cards(in: section), expected, "\(owners) in \(section)")
            }
            XCTAssertEqual(store.base.pullRequests, cached, "A selection never changes the cached cards")
        }
    }

    func testKeepOnlySelectedOwnersPrunesStateAndBackup() async throws {
        let acme = card("acme", "app", 1, "Synthetic acme title")
        let beta = card("beta", "lib", 2, "Synthetic beta-only title")
        let pinned = card("beta", "kit", 3, "Synthetic pinned beta title")
        let (store, client) = try await startStore(cards: [acme, beta, pinned]) { state in
            state.pins = [pinned.reference]
            state.ownerSelection = OwnerSelection(["acme"])
            state.pullRequests = [acme, beta, pinned]
        }
        let shownBefore = store.cards(in: .waiting).map(\.card.id)

        store.setKeepsOnlySelectedOwners(true)
        XCTAssertEqual(Set(store.base.pullRequests.map(\.id)), [acme.id, pinned.id])
        XCTAssertEqual(
            store.cards(in: .waiting).map(\.card.id), shownBefore, "Pruning changes what is saved, not what shows")
        // The owner control still counts the other owner's cards, from memory.
        XCTAssertEqual(store.ownerSummaries.map(\.owner), ["acme", "beta"])
        XCTAssertEqual(store.ownerSummaries.map(\.cardCount), [1, 2])
        let saved = await store.flush()
        XCTAssertTrue(saved)
        var file = try String(contentsOf: store.stateURL, encoding: .utf8)
        XCTAssertFalse(file.contains("Synthetic beta-only title"))
        XCTAssertTrue(file.contains("Synthetic pinned beta title"), "Pins stay on disk")
        XCTAssertTrue(file.contains("Synthetic acme title"))
        let backup = try String(decoding: StowBackup.encode(await store.portableSnapshot()), as: UTF8.self)
        XCTAssertFalse(backup.contains("Synthetic beta-only title"))
        XCTAssertTrue(backup.contains("Synthetic pinned beta title"))

        // A refresh keeps other owners' cards in memory only.
        await store.refresh()
        XCTAssertEqual(Set(store.base.pullRequests.map(\.id)), [acme.id, pinned.id])
        XCTAssertEqual(store.ownerSummaries.map(\.cardCount), [1, 2])
        _ = await store.flush()
        file = try String(contentsOf: store.stateURL, encoding: .utf8)
        XCTAssertFalse(file.contains("Synthetic beta-only title"))

        // Unpinning lets a card of an owner outside the selection leave the disk too, and pinning brings it back
        // from memory with its title.
        store.togglePin(pinned.reference)
        XCTAssertEqual(store.base.pullRequests.map(\.id), [acme.id])
        XCTAssertEqual(store.ownerSummaries.map(\.cardCount), [1, 2])
        var refreshes = await client.refreshes
        store.togglePin(pinned.reference)
        XCTAssertEqual(Set(store.base.pullRequests.map(\.id)), [acme.id, pinned.id])
        XCTAssertEqual(store.base.pullRequests.first { $0.id == pinned.id }?.title, "Synthetic pinned beta title")
        var refreshed = await waitUntil { await client.refreshes > refreshes && !store.isRefreshing }
        XCTAssertTrue(refreshed, "Pinning refreshes")

        // Adding an owner shows its cards at once and refreshes; so does taking one out.
        refreshes = await client.refreshes
        store.setOwnerSelection(OwnerSelection(["acme", "beta"]))
        XCTAssertEqual(Set(store.cards(in: .waiting).map(\.card.id)), [acme.id, beta.id])
        XCTAssertEqual(store.cards(in: .watching).map(\.card.id), [pinned.id])
        refreshed = await waitUntil { await client.refreshes > refreshes && !store.isRefreshing }
        XCTAssertTrue(refreshed)
        refreshes = await client.refreshes
        store.setOwnerSelection(OwnerSelection(["acme"]))
        XCTAssertEqual(Set(store.base.pullRequests.map(\.id)), [acme.id, pinned.id])
        refreshed = await waitUntil { await client.refreshes > refreshes && !store.isRefreshing }
        XCTAssertTrue(refreshed)
        XCTAssertEqual(Set(store.base.pullRequests.map(\.id)), [acme.id, pinned.id])
        _ = await store.flush()

        // Reopened, the profile knows other owners only from what it kept: its pins.
        store.stop()
        let reopened = AppStore(stateURL: store.stateURL, githubClient: client, accessoryProviders: [])
        await reopened.start()
        defer { reopened.stop() }
        XCTAssertTrue(reopened.base.keepsOnlySelectedOwners)
        XCTAssertEqual(Set(reopened.base.pullRequests.map(\.id)), [acme.id, pinned.id])
        XCTAssertEqual(reopened.ownerSummaries.map(\.cardCount), [1, 1])

        // Turning the setting off saves every owner's cards again from the next refresh on.
        await reopened.refresh()
        XCTAssertEqual(reopened.ownerSummaries.map(\.cardCount), [1, 2])
        reopened.setKeepsOnlySelectedOwners(false)
        XCTAssertEqual(Set(reopened.base.pullRequests.map(\.id)), [acme.id, beta.id, pinned.id])
        _ = await reopened.flush()
        XCTAssertTrue(try String(contentsOf: store.stateURL, encoding: .utf8).contains("Synthetic beta-only title"))
    }

    func testLinkedNotesHiddenOnlyWithSetting() async throws {
        let acme = card("acme", "app", 1, "Synthetic acme card")
        let beta = card("beta", "lib", 2, "Synthetic beta card")
        let pinned = card("beta", "kit", 3, "Synthetic pinned beta card")
        let standalone = Note(markdown: "Synthetic standalone note")
        let acmeNote = Note(markdown: "Synthetic acme note", pullRequest: acme.reference)
        let betaNote = Note(markdown: "Synthetic beta note", pullRequest: beta.reference)
        let detached = Note(markdown: "Synthetic detached beta note", pullRequest: beta.reference, isDetached: true)
        let pinnedNote = Note(markdown: "Synthetic pinned beta note", pullRequest: pinned.reference)
        let notes = [standalone, acmeNote, betaNote, detached, pinnedNote]
        let (_, session, _) = try await startProfile(cards: [acme, beta, pinned]) { state in
            state.notes = notes
            state.pins = [pinned.reference]
            state.pullRequests = [acme, beta, pinned]
            state.ownerSelection = OwnerSelection(["acme"])
        }
        let store = session.store
        XCTAssertEqual(session.noteWindows[detached.id]?.isVisible, true)

        // Notes on listed cards sit under them; the beta card is filtered out, so its notes are in Notes.
        XCTAssertEqual(store.boardNotes.underCards[acme.reference.item]?.map(\.id), [acmeNote.id])
        XCTAssertEqual(store.boardNotes.underCards[pinned.reference.item]?.map(\.id), [pinnedNote.id])
        // Off by default: the selection never hides notes.
        XCTAssertEqual(store.visibleNotes.map(\.id), [standalone.id, betaNote.id, detached.id])
        // Stepping reaches every note the board shows, those under cards too.
        XCTAssertEqual(Set(store.noteIDsInBoardOrder), Set(notes.map(\.id)))
        XCTAssertEqual(store.noteIDsInBoardOrder.count, notes.count)
        XCTAssertEqual(NotesHeading(store: store), NotesHeading(count: 3, hiddenCount: 0))
        XCTAssertNil(NotesHeading(store: store).detail)

        store.setHidesNotesForHiddenOwners(true)
        // Standalone notes always show, and so do notes on cards the board lists.
        XCTAssertEqual(store.visibleNotes.map(\.id), [standalone.id])
        XCTAssertEqual(NotesHeading(store: store), NotesHeading(count: 1, hiddenCount: 2))
        XCTAssertEqual(NotesHeading(store: store).detail, "2 hidden")
        XCTAssertEqual(store.boardNotes.underCards[pinned.reference.item]?.map(\.id), [pinnedNote.id])
        // Hiding a board note keeps the note, and a detached note's window stays open.
        XCTAssertEqual(store.snapshot().notes.map(\.id), notes.map(\.id))
        XCTAssertEqual(session.noteWindows[detached.id]?.isVisible, true)
        let saved = await store.flush()
        XCTAssertTrue(saved)
        let persisted = try await StateRepository(url: store.stateURL).load()
        XCTAssertTrue(persisted.boardLayout.hidesNotesForHiddenOwners)
        XCTAssertEqual(persisted.notes.count, notes.count)

        // All organizations hides nothing, and the beta card lists its notes under it.
        store.setOwnerSelection(OwnerSelection())
        XCTAssertEqual(store.boardNotes.underCards[beta.reference.item]?.map(\.id), [betaNote.id, detached.id])
        XCTAssertEqual(store.visibleNotes.map(\.id), [standalone.id])
        XCTAssertNil(NotesHeading(store: store).detail)
        // Without GitHub there are no cards and no owner control, so every note is in Notes.
        store.setOwnerSelection(OwnerSelection(["acme"]))
        XCTAssertEqual(store.visibleNotes.count, 1)
        store.setGitHubEnabled(false)
        XCTAssertEqual(store.visibleNotes.map(\.id), notes.map(\.id))
    }

    func testANoteFollowsItsCardAndOpensTheSectionThatHoldsIt() async throws {
        let newer = card("acme", "app", 1, "Synthetic newer card")
        let older = card("acme", "kit", 2, "Synthetic older card")
        let (store, _) = try await startStore(cards: [newer, older]) { state in
            state.pullRequests = [newer, older]
            state.collapsedSections = ["waiting", "notes"]
            state.boardLayout.visiblePullRequests = 1
        }
        let id = store.addNote(reference: older.reference)
        XCTAssertEqual(store.boardNotes.underCards[older.reference.item]?.map(\.id), [id])
        XCTAssertTrue(store.visibleNotes.isEmpty)
        XCTAssertEqual(store.sectionID(holding: id), "waiting")
        XCTAssertFalse(store.sectionIsCollapsed("waiting"), "Adding the note opens the section with its card")
        XCTAssertTrue(store.sectionIsCollapsed("notes"))
        XCTAssertEqual(store.focusNoteID, id)

        // A card with notes always shows and, like a pinned one, takes the room before Show more.
        func listed(keeping: Set<ModuleItemKey>) -> [String] {
            SectionCards(
                store.cards(in: .waiting), layout: store.base.boardLayout, keeping: keeping, expanded: false
            ).groups.flatMap { $0.cards.map(\.card.id) }
        }
        XCTAssertEqual(listed(keeping: []), [newer.id])
        XCTAssertEqual(listed(keeping: Set(store.boardNotes.underCards.keys)), [older.id])

        // Once the card leaves the board, the note moves to Notes and focusing it opens Notes.
        store.dismiss(older.reference)
        XCTAssertNil(store.boardNotes.underCards[older.reference.item])
        XCTAssertEqual(store.visibleNotes.map(\.id), [id])
        store.requestFocus(id)
        XCTAssertFalse(store.sectionIsCollapsed("notes"))
    }

    func testNotesOnWatchedAndMergedCardsOpenTheirSections() async throws {
        let watched = card("beta", "kit", 3, "Synthetic watched card")
        var merged = card("acme", "app", 4, "Synthetic merged card")
        merged.state = "MERGED"
        let (store, _) = try await startStore(cards: [watched, merged]) { state in
            state.pins = [watched.reference]
            state.pullRequests = [watched, whileOpen(merged)]
            state.collapsedSections = ["watching"]
        }
        await store.refresh()
        let onWatched = store.addNote(reference: watched.reference)
        XCTAssertEqual(store.boardNotes.underCards[watched.reference.item]?.map(\.id), [onWatched])
        XCTAssertEqual(store.sectionID(holding: onWatched), "watching")
        XCTAssertFalse(store.sectionIsCollapsed("watching"), "Adding the note opens Watching")
        let onMerged = store.addNote(reference: merged.reference)
        XCTAssertEqual(store.boardNotes.underCards[merged.reference.item]?.map(\.id), [onMerged])
        XCTAssertEqual(store.sectionID(holding: onMerged), "merged")
        XCTAssertFalse(store.sectionIsCollapsed("merged"), "Adding the note opens Merged")
        XCTAssertEqual(store.base.expandedSections, ["merged"])
    }

    func testTurningOffReviewedPullRequestsDropsThemAtOnce() async throws {
        var reviewed = card("acme", "app", 1, "Synthetic reviewed card")
        reviewed.isReviewedByViewer = true
        var requested = card("acme", "lib", 2, "Synthetic review request", reviewRequested: true)
        requested.isReviewedByViewer = true
        let (store, _) = try await startStore(cards: [reviewed, requested]) { state in
            state.pullRequests = [reviewed, requested]
            state.keepsReviewedPullRequests = true
        }
        XCTAssertEqual(store.base.pullRequests.map(\.id), [reviewed.id, requested.id])
        store.setKeepsReviewedPullRequests(false)
        XCTAssertEqual(store.base.pullRequests.map(\.id), [requested.id], "A card asking for your review stays")
    }

    func testNoteMovesSkipHiddenNotesAndSurviveARestart() async throws {
        let beta = card("beta", "lib", 2, "Synthetic beta card")
        let first = Note(markdown: "Synthetic first note")
        let hidden = Note(markdown: "Synthetic hidden beta note", pullRequest: beta.reference)
        let second = Note(markdown: "Synthetic second note")
        let third = Note(markdown: "Synthetic third note", isDetached: true)
        let (store, _) = try await startStore(cards: [beta]) { state in
            state.notes = [first, hidden, second, third]
            state.pullRequests = [beta]
            state.ownerSelection = OwnerSelection(["acme"])
            state.boardLayout.hidesNotesForHiddenOwners = true
        }
        XCTAssertEqual(store.visibleNotes.map(\.id), [first.id, second.id, third.id])
        store.moveNote(second.id, .up)
        XCTAssertEqual(store.notes.map(\.id), [second.id, first.id, hidden.id, third.id], "The hidden note stays")
        store.moveNote(third.id, .top)
        XCTAssertEqual(store.visibleNotes.map(\.id), [third.id, second.id, first.id])
        store.moveNote(third.id, .down)
        store.moveNote(first.id, onto: third.id)
        XCTAssertEqual(store.visibleNotes.map(\.id), [second.id, first.id, third.id])
        XCTAssertEqual(store.notes.map(\.id), [second.id, first.id, third.id, hidden.id])
        // New notes still start at the top.
        let added = store.addNote("Synthetic new note")
        XCTAssertEqual(store.visibleNotes.first?.id, added)

        let saved = await store.flush()
        XCTAssertTrue(saved)
        let persisted = try await StateRepository(url: store.stateURL).load()
        XCTAssertEqual(persisted.notes.map(\.id), [added, second.id, first.id, third.id, hidden.id])
    }

    func testPastingOnlyAPullRequestLinkAddsANoteWhileGitHubIsOff() async throws {
        let (store, _) = try await startStore(cards: [])
        let link = "https://github.com/acme/app/pull/7"
        store.pasteOutsideEditor(link)
        XCTAssertEqual(store.base.pins.map(\.number), [7])
        XCTAssertTrue(store.notes.isEmpty, "Its card shows instead")

        store.setGitHubEnabled(false)
        let other = "https://github.com/acme/app/pull/8"
        store.pasteOutsideEditor(other)
        XCTAssertEqual(store.notes.map(\.markdown), [other])
        XCTAssertEqual(store.base.pins.map(\.number), [7, 8])
    }

    func testPastingAWebAddressWithTextMakesALinkedNoteAndCopyWithLinkAddsIt() async throws {
        let (store, _) = try await startStore(cards: [])
        store.pasteOutsideEditor("https://example.com/spec\nRead before standup.")
        let note = try XCTUnwrap(store.notes.first)
        XCTAssertEqual(note.markdown, "Read before standup.")
        XCTAssertEqual(note.link, .web(try XCTUnwrap(WebLink("https://example.com/spec"))))
        XCTAssertEqual(store.visibleNotes.map(\.id), [note.id])

        let pasteboard = NSPasteboard(name: .init("stow.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        store.copyWithLink(note.id, to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "Read before standup.\n\nhttps://example.com/spec")

        store.setLink(note.id, to: nil)
        XCTAssertNil(note.link)
        store.copyWithLink(note.id, to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "Read before standup.")
        let saved = await store.flush()
        XCTAssertTrue(saved)
        let persisted = try await StateRepository(url: store.stateURL).load()
        XCTAssertNil(persisted.notes.first?.link)
    }

    func testMergedAndClosedCardsGoToMergedUnlessPinned() async throws {
        func terminal(_ owner: String, _ number: Int, _ state: String) -> PullRequestSnapshot {
            var snapshot = card(owner, "app", number, "Synthetic \(state.lowercased()) card \(number)")
            snapshot.state = state
            return snapshot
        }
        let open = card("acme", "app", 1, "Synthetic open card")
        let merged = terminal("acme", 2, "MERGED")
        let closed = terminal("beta", 3, "CLOSED")
        let pinnedMerged = terminal("beta", 4, "MERGED")
        let (store, _) = try await startStore(cards: [open, merged, closed, pinnedMerged]) {
            $0.pins = [pinnedMerged.reference]
            $0.pullRequests = [whileOpen(merged), whileOpen(closed)]
        }
        await store.refresh()
        XCTAssertEqual(
            store.cards(in: .waiting).map(\.card.id), [pinnedMerged.id, open.id], "Pinned cards stay in Waiting")
        XCTAssertEqual(store.cards(in: .merged).map(\.card.id), [merged.id, closed.id])
        XCTAssertEqual(store.cards(in: .merged).map(\.card.status?.headline), ["Merged", "Closed"])
        XCTAssertTrue(store.cards(in: .needsYou).isEmpty)

        // Collapsed at first; opening it is saved.
        let mergedID = BoardLayout.Section.merged.rawValue
        XCTAssertTrue(store.sectionIsCollapsed(mergedID))
        store.toggleSection(mergedID)
        XCTAssertFalse(store.sectionIsCollapsed(mergedID))
        XCTAssertTrue(store.base.collapsedSections.isEmpty)
        let saved = await store.flush()
        XCTAssertTrue(saved)
        let persisted = try await StateRepository(url: store.stateURL).load()
        XCTAssertEqual(persisted.expandedSections, [mergedID])
        XCTAssertFalse(persisted.sectionIsCollapsed(mergedID))

        // Dismissing takes a card out at once; with none left, the section hides.
        store.dismiss(merged.reference)
        XCTAssertEqual(store.cards(in: .merged).map(\.card.id), [closed.id])
        store.dismiss(closed.reference)
        XCTAssertTrue(store.cards(in: .merged).isEmpty)
        XCTAssertEqual(store.cards(in: .waiting).map(\.card.id), [pinnedMerged.id, open.id])
    }

    func testAShorterKeepTimeTakesMergedCardsOffAtOnce() async throws {
        var merged = card("acme", "app", 1, "Synthetic merged card")
        merged.state = "MERGED"
        var pinned = card("acme", "app", 2, "Synthetic pinned merged card")
        pinned.state = "MERGED"
        let open = card("acme", "app", 3, "Synthetic open card")
        let (store, _) = try await startStore(cards: [merged, pinned, open]) {
            $0.pins = [pinned.reference]
            $0.pullRequests = [whileOpen(merged)]
        }
        XCTAssertEqual(store.base.terminalCardKeepTime, .day)
        await store.refresh()
        XCTAssertEqual(store.cards(in: .merged).map(\.card.id), [merged.id])
        store.setTerminalCardKeepTime(.week)
        store.setTerminalCardKeepTime(.hour)
        XCTAssertEqual(store.cards(in: .merged).map(\.card.id), [merged.id], "Seen moments ago")
        store.setTerminalCardKeepTime(.dontKeep)
        XCTAssertTrue(store.cards(in: .merged).isEmpty)
        XCTAssertEqual(Set(store.base.pullRequests.map(\.id)), [pinned.id, open.id])

        // Refreshes now drop merged cards, and a longer time chosen again brings none back; pins stay in Waiting.
        await store.refresh()
        XCTAssertTrue(store.cards(in: .merged).isEmpty)
        XCTAssertEqual(store.cards(in: .waiting).map(\.card.id), [pinned.id, open.id])
        store.setTerminalCardKeepTime(.week)
        await store.refresh()
        XCTAssertTrue(store.cards(in: .merged).isEmpty)
        store.setTerminalCardKeepTime(.dontKeep)
        let saved = await store.flush()
        XCTAssertTrue(saved)
        let persisted = try await StateRepository(url: store.stateURL).load()
        XCTAssertEqual(persisted.terminalCardKeepTime, .dontKeep)
    }

    func testOwnerControlAppearsWithSeveralOwnersAndChangesTheSelection() async throws {
        let acme = card("acme", "app", 1, "Synthetic acme card")
        let beta = card("beta", "lib", 2, "Synthetic beta card")
        let (_, session, client) = try await startProfile(cards: [acme]) { $0.pullRequests = [acme] }
        let store = session.store
        // One profile and one owner: the header has no owner control.
        let laidOut = await layOut(session)
        XCTAssertTrue(laidOut)
        XCTAssertFalse(store.showsOwnerControl)
        XCTAssertTrue(pullDowns(in: session.board.contentView, identifier: "board.ownerMenu").isEmpty)

        await client.answer(with: [acme, beta])
        await store.refresh()
        XCTAssertTrue(store.showsOwnerControl)
        let button = try await ownerButton(in: session)
        XCTAssertEqual(button.accessibilityIdentifier(), "board.ownerMenu")
        XCTAssertEqual(button.accessibilityLabel(), "Organizations")
        XCTAssertEqual(button.accessibilityValue() as? String, "All organizations")
        XCTAssertEqual(button.toolTip, "Organizations")
        XCTAssertEqual(menuTitles(button), ["All organizations", "", "acme (1)", "beta (1)", "", "Add organization…"])
        XCTAssertEqual(menuStates(button), [.on, .off, .off, .off])

        perform("beta (1)", in: button)
        XCTAssertEqual(store.base.ownerSelection.owners, ["beta"])
        XCTAssertEqual(store.cards(in: .waiting).map(\.card.id), [beta.id])
        XCTAssertEqual(menuStates(button), [.off, .off, .on, .off])
        let described = await waitUntil {
            session.board.contentView?.layoutSubtreeIfNeeded()
            return button.accessibilityValue() as? String == "beta"
        }
        XCTAssertTrue(described)
        XCTAssertEqual(button.toolTip, "Organizations: beta")
        perform("acme (1)", in: button)
        XCTAssertEqual(store.base.ownerSelection.owners, ["acme", "beta"])
        perform("beta (1)", in: button)
        XCTAssertEqual(store.base.ownerSelection.owners, ["acme"])
        perform("All organizations", in: button)
        XCTAssertTrue(store.base.ownerSelection.isAll)
        XCTAssertEqual(menuStates(button), [.on, .off, .off, .off])

        // Owners follow the owner order, which grouping also uses.
        await client.answer(with: [acme, beta, card("beta", "kit", 3, "Synthetic second beta card")])
        await store.refresh()
        store.setOwnerOrder(.mostCards)
        XCTAssertEqual(menuTitles(button), ["All organizations", "", "beta (2)", "acme (1)", "", "Add organization…"])
    }

    func testOwnerGroupingSettingsPersist() async throws {
        // Waiting cards, newest first: beta, acme, beta, acme, beta.
        let cards = [
            card("beta", "one", 1, "Synthetic card 1"), card("acme", "two", 2, "Synthetic card 2"),
            card("beta", "three", 3, "Synthetic card 3"), card("acme", "four", 4, "Synthetic card 4"),
            card("beta", "five", 5, "Synthetic card 5"),
        ]
        let (store, _) = try await startStore(cards: cards)
        await store.refresh()
        let waiting = store.cards(in: .waiting)
        XCTAssertEqual(waiting.map(\.number), [1, 2, 3, 4, 5])
        store.setGrouping(.organization)
        store.setOwnerOrder(.mostCards)
        let saved = await store.flush()
        XCTAssertTrue(saved)
        let persisted = try await StateRepository(url: store.stateURL).load()
        XCTAssertTrue(persisted.boardLayout.groupByOwner)
        XCTAssertEqual(persisted.boardLayout.ownerOrder, .mostCards)
    }

    func testPinnedCardsMoveFirst() async throws {
        let cards = (1...5).map {
            var authored = card("acme", "app", $0, "Synthetic card \($0)")
            authored.isViewerAuthor = true
            return authored
        }
        let (store, _) = try await startStore(cards: cards)
        await store.refresh()
        XCTAssertEqual(store.cards(in: .waiting).map(\.number), [1, 2, 3, 4, 5])

        store.togglePin(cards[4].reference)

        let waiting = store.cards(in: .waiting)
        XCTAssertEqual(waiting.map(\.number), [5, 1, 2, 3, 4], "A pinned card moves to the top")
    }

    func testAddingAnOwnerRefreshesWhenKeepingOnlySelectedOwners() async throws {
        // An owner added before it has cards lists with a count of zero. Keeping only selected owners on disk,
        // adding one refreshes at once so its cards arrive.
        let acme = card("acme", "app", 1, "Synthetic acme card")
        let (store, client) = try await startStore(cards: [acme]) { state in
            state.pullRequests = [acme]
            state.ownerSelection = OwnerSelection(["acme"])
            state.keepsOnlySelectedOwners = true
        }
        let refreshes = await client.refreshes
        store.setOwnerSelection(store.base.ownerSelection.adding("synthetic-gamma"))
        XCTAssertEqual(store.base.ownerSelection.owners, ["acme", "synthetic-gamma"])
        XCTAssertEqual(
            store.ownerSummaries.last, OwnerSummary(owner: "synthetic-gamma", cardCount: 0, isSelected: true))
        let refreshed = await waitUntil { await client.refreshes > refreshes && !store.isRefreshing }
        XCTAssertTrue(refreshed)
    }

    // MARK: helpers

    /// An open pull request by someone else, newest first by number.
    private func card(
        _ owner: String, _ repository: String, _ number: Int, _ title: String, reviewRequested: Bool = false
    ) -> PullRequestSnapshot {
        PullRequestSnapshot(
            reference: PullRequestReference(owner: owner, repository: repository, number: number), title: title,
            isViewerAuthor: false, state: "OPEN", hasDirectReviewRequest: reviewRequested,
            updatedAt: Date(timeIntervalSinceReferenceDate: 800_000_000 - Double(number) * 60))
    }

    /// The card as it was while still open, before a refresh saw it merged or closed.
    private func whileOpen(_ card: PullRequestSnapshot) -> PullRequestSnapshot {
        var open = card
        open.state = "OPEN"
        return open
    }

    /// A started store with GitHub on, in a new folder, answered by a client that holds `cards`.
    private func startStore(
        cards: [PullRequestSnapshot], _ configure: (inout AppState) -> Void = { _ in }
    ) async throws -> (AppStore, OwnerClient) {
        let folder = try makeDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try await seed(folder, configure)
        let client = OwnerClient(cards: cards)
        let store = AppStore(
            stateURL: folder.appendingPathComponent("state.json"), githubClient: client, accessoryProviders: [])
        await store.start()
        addTeardownBlock { @MainActor in store.stop() }
        return (store, client)
    }

    // MARK: Review comments

    func testReviewCommentsStartSeenAndCountNewOnesUntilTheCardIsExpanded() async throws {
        var acme = card("acme", "app", 1, "Synthetic acme card")
        let earlier = ReviewThreadSummary(
            isResolved: false, lastCommentAuthor: "reviewer", lastCommentAt: .now.addingTimeInterval(-3600))
        acme.reviewActivity = ReviewActivity(threads: [earlier])
        let (store, client) = try await startStore(cards: [acme])
        await store.refresh()
        let seen = try XCTUnwrap(store.base.reviewSeenAt[acme.id], "A card seen for the first time starts as seen")
        var badge = try XCTUnwrap(store.badge(for: acme.reference))
        XCTAssertEqual(badge.count, 1)
        XCTAssertEqual(badge.newCount, 0)

        let mine = ReviewThreadSummary(
            isResolved: false, lastCommentAuthor: "synthetic-viewer", lastCommentAt: seen.addingTimeInterval(60))
        let theirs = ReviewThreadSummary(
            isResolved: true, lastCommentAuthor: "reviewer", lastCommentAt: seen.addingTimeInterval(120))
        acme.reviewActivity = ReviewActivity(threads: [earlier, mine, theirs])
        await client.answer(with: [acme])
        await store.refresh()
        XCTAssertEqual(store.base.reviewSeenAt[acme.id], seen, "A refresh never marks a card seen")
        badge = try XCTUnwrap(store.badge(for: acme.reference))
        XCTAssertEqual(badge.count, 2)
        XCTAssertEqual(badge.newCount, 1, "Only someone else's comment is new")
        XCTAssertEqual(badge.accessibilityLabel, "2 unresolved conversations, 1 new comment")

        store.toggleDetails(acme.reference)
        let expandedAt = try XCTUnwrap(store.base.reviewSeenAt[acme.id])
        XCTAssertGreaterThan(expandedAt, seen)
        // The comment came after the card was seen at first, but before it was expanded.
        acme.reviewActivity = ReviewActivity(threads: [
            earlier, mine,
            ReviewThreadSummary(isResolved: true, lastCommentAuthor: "reviewer", lastCommentAt: expandedAt),
        ])
        await client.answer(with: [acme])
        await store.refresh()
        XCTAssertEqual(store.badge(for: acme.reference)?.newCount, 0)
        let saved = await store.flush()
        XCTAssertTrue(saved)
        let persisted = try await StateRepository(url: store.stateURL).load()
        let persistedSeen = try XCTUnwrap(persisted.reviewSeenAt[acme.id])
        XCTAssertEqual(persistedSeen.timeIntervalSince(expandedAt), 0, accuracy: 1, "Saved to the second")
    }

    func testSeenDatesFollowTheSavedCardsOnly() async throws {
        var acme = card("acme", "app", 1, "Synthetic acme card")
        var beta = card("beta", "lib", 2, "Synthetic beta card")
        let thread = ReviewThreadSummary(isResolved: false, lastCommentAuthor: "reviewer", lastCommentAt: .now)
        acme.reviewActivity = ReviewActivity(threads: [thread])
        beta.reviewActivity = ReviewActivity(threads: [thread])
        let (store, _) = try await startStore(cards: [acme, beta]) {
            $0.ownerSelection = OwnerSelection(["acme"])
            $0.keepsOnlySelectedOwners = true
        }
        await store.refresh()
        XCTAssertEqual(Set(store.base.reviewSeenAt.keys), [acme.id], "Another owner's card leaves no ID on disk")
    }

    func testAStaleCardShowsNoReviewBadge() async throws {
        var acme = card("acme", "app", 1, "Synthetic acme card")
        acme.reviewActivity = ReviewActivity(threads: [
            ReviewThreadSummary(isResolved: false, lastCommentAuthor: "reviewer", lastCommentAt: .now)
        ])
        let (store, client) = try await startStore(cards: [acme])
        await store.refresh()
        XCTAssertNotNil(store.badge(for: acme.reference))
        var failed = acme
        failed.reviewActivity = nil
        failed.markStale()
        await client.answer(with: [failed])
        await store.refresh()
        let card = try XCTUnwrap(store.base.pullRequests.first)
        XCTAssertEqual(card.reviewActivity, acme.reviewActivity, "The last good activity is kept")
        XCTAssertNil(store.badge(for: acme.reference), "but not shown while the card is stale")
    }

    /// A started profile with its board, GitHub on, answered by a client that holds `cards`.
    private func startProfile(
        cards: [PullRequestSnapshot], _ configure: (inout AppState) -> Void = { _ in }
    ) async throws -> (ProfileManager, ProfileSession, OwnerClient) {
        let folder = try makeDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try await seed(folder, configure)
        let client = OwnerClient(cards: cards)
        let manager = ProfileManager(
            dataFolder: folder, isDemo: false, githubOverride: { _ in client }, accessoryProviders: [])
        manager.alert = { alert in
            XCTFail("Unexpected alert \(alert)")
            return false
        }
        let started = await manager.start()
        XCTAssertTrue(started)
        addTeardownBlock { @MainActor in
            for session in manager.sessions.values { session.stop() }
        }
        return (manager, try XCTUnwrap(manager.activeSession), client)
    }

    private func seed(_ folder: URL, _ configure: (inout AppState) -> Void) async throws {
        var state = AppState()
        state.githubEnabled = true
        state.viewerLogin = "synthetic-viewer"
        configure(&state)
        try await StateRepository(url: folder.appendingPathComponent("state.json")).save(state)
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "StowOwnerViewTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Waits until SwiftUI has laid out the board, which always has the profile menu button.
    private func layOut(_ session: ProfileSession) async -> Bool {
        await waitUntil {
            session.board.contentView?.layoutSubtreeIfNeeded()
            return !self.pullDowns(in: session.board.contentView, identifier: "board.profileMenu").isEmpty
        }
    }

    /// The board header's owner menu button, once SwiftUI has laid it out.
    private func ownerButton(
        in session: ProfileSession, file: StaticString = #filePath, line: UInt = #line
    ) async throws -> PullDownButton {
        var found: PullDownButton?
        _ = await waitUntil {
            session.board.contentView?.layoutSubtreeIfNeeded()
            found = self.pullDowns(in: session.board.contentView, identifier: "board.ownerMenu").first
            return found != nil
        }
        return try XCTUnwrap(found, "The board header has no owner menu button", file: file, line: line)
    }

    /// The board's pull-down buttons with the accessibility identifier.
    private func pullDowns(in root: NSView?, identifier: String) -> [PullDownButton] {
        subviews(of: PullDownButton.self, in: root).filter { $0.accessibilityIdentifier() == identifier }
    }

    private func subviews<View: NSView>(of type: View.Type, in root: NSView?) -> [View] {
        guard let root else { return [] }
        return ((root as? View).map { [$0] } ?? []) + root.subviews.flatMap { subviews(of: type, in: $0) }
    }

    /// The menu's items as it opens, after the button's own face item; separators read "".
    private func menuTitles(_ button: NSPopUpButton) -> [String] {
        guard let menu = button.menu else { return [] }
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu.items.dropFirst().map(\.title)
    }

    /// The marks of the menu's items as it opens, leaving out separators.
    private func menuStates(_ button: NSPopUpButton) -> [NSControl.StateValue] {
        guard let menu = button.menu else { return [] }
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu.items.dropFirst().filter { !$0.isSeparatorItem }.map(\.state)
    }

    private func perform(
        _ title: String, in button: NSPopUpButton, file: StaticString = #filePath, line: UInt = #line
    ) {
        guard let menu = button.menu else { return XCTFail("The button has no menu", file: file, line: line) }
        menu.delegate?.menuNeedsUpdate?(menu)
        guard let index = menu.items.firstIndex(where: { $0.title == title }) else {
            return XCTFail("The menu has no item \(title)", file: file, line: line)
        }
        menu.performActionForItem(at: index)
    }

    private func waitUntil(_ predicate: @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<100 {
            if await predicate() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return await predicate()
    }
}

/// Answers each refresh with the cards it holds, as the login it is set to, and counts refreshes. Like `GHClient`,
/// it throws when it answers as a login other than the expected one.
private actor OwnerClient: GitHubClient {
    private var cards: [PullRequestSnapshot]
    private var login = "synthetic-viewer"
    private var isComplete = true
    private var warning: String?
    private(set) var refreshes = 0

    init(cards: [PullRequestSnapshot]) { self.cards = cards }

    func answer(with cards: [PullRequestSnapshot]) { self.cards = cards }
    func answer(as login: String) { self.login = login }

    func answer(isComplete: Bool, warning: String?) {
        self.isComplete = isComplete
        self.warning = warning
    }

    func refresh(pins: [PullRequestReference], previous: [PullRequestSnapshot], expectedViewerLogin: String?)
        async throws -> GitHubRefreshResult
    {
        refreshes += 1
        if let expectedViewerLogin, expectedViewerLogin.caseInsensitiveCompare(login) != .orderedSame {
            throw GitHubError.accountMismatch(actualLogin: login)
        }
        return .init(viewerLogin: login, snapshots: cards, isComplete: isComplete, warning: warning)
    }

    func details(for reference: PullRequestReference) async throws -> PullRequestDetails {
        throw GitHubError.requestFailed
    }
}
