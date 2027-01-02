import AppKit
import StowCore

/// What can be done with a note, for its own buttons and menus and the menu bar's Note menu.
@MainActor struct NoteCommands {
    typealias Item = PullDownMenu.Item

    let store: AppStore
    let note: NoteModel
    /// True in the note's own window.
    let detached: Bool

    private var appearance: NSAppearance? { store.theme.snapshot.appKitAppearance }

    /// The ⋯ menu: links, the Markdown file, secure notes, moves within Notes, and the sample accessory once it is on.
    var more: [[Item]] {
        let id = note.id
        var links: [Item] = []
        // A secure note takes no links, so nothing copies its secret beside one. One it still has can go.
        if note.secure != nil, note.link != nil {
            links.append(.init(title: "Remove link") { store.setLink(id, to: nil) })
        } else if note.secure == nil {
            switch note.link {
            case nil:
                links.append(
                    .init(title: "Add link…") {
                        if let link = AddLinkPrompt.run(appearance: appearance) { store.setLink(id, to: link) }
                    })
            case .pullRequest: links.append(.init(title: "Remove pull request link") { store.unlinkPullRequest(id) })
            case .web, .moduleItem: links.append(.init(title: "Remove link") { store.setLink(id, to: nil) })
            }
            if note.link?.url != nil { links.append(.init(title: "Copy with link") { store.copyWithLink(id) }) }
        }
        let value = note.value
        var sections = links.isEmpty ? [] : [links]
        // A secure note has no Markdown file worth showing.
        if note.secure == nil {
            sections.append([.init(title: "Show Markdown file") { DataTransferActions.showNoteFile(value, store: store) }])
        }
        if note.secure != nil {
            sections.append([.init(title: "Make plain note…") { confirmMakePlain() }])
        } else if store.secureNotesEnabled, !store.storageNeedsRecovery, !note.markdown.allSatisfy(\.isWhitespace) {
            sections.append([
                .init(title: "Make secure…") {
                    let title = store.hidesNotePreviews ? "" : note.value.secureTitleSuggestion
                    SecureNotePrompt.run(appearance: appearance, title: title, asksSecret: false) { answer in
                        store.makeSecure(id, title: answer.title, expiry: answer.expiry)
                    }
                }
            ])
        }
        let listed = store.visibleNotes.map(\.id)
        if let index = listed.firstIndex(of: id), listed.count > 1 {
            var moves: [Item] = []
            if index > 0 {
                moves.append(.init(title: "Move Up") { store.moveNote(id, .up) })
                moves.append(.init(title: "Move to Top") { store.moveNote(id, .top) })
            }
            if index + 1 < listed.count { moves.append(.init(title: "Move Down") { store.moveNote(id, .down) }) }
            sections.append(moves)
        }
        let sampleOnHere = store.sampleEnabled(noteID: id)
        if sampleOnHere || store.sampleEnabled() {
            let title = sampleOnHere ? "Disable sample accessory" : "Enable sample accessory"
            sections.append([.init(title: title) { store.toggleSample(noteID: id) }])
        }
        return sections
    }

    /// The color button's row of swatches.
    var colors: Item {
        let id = note.id
        let current = note.color
        let swatches: [Item] =
            [.init(title: "None", state: current == nil ? .on : .off) { store.setColor(id, to: nil) }]
            + NoteColor.allCases.map { color in
                .init(title: color.title, state: current == color ? .on : .off, swatch: color.swatch) {
                    store.setColor(id, to: color)
                }
            }
        return .init(title: "Color", submenu: swatches, isPalette: true)
    }

    /// The menu bar's Note menu, for the note it names first.
    var menuBar: [[Item]] {
        let id = note.id
        var window: [Item] = []
        if detached {
            window.append(
                .init(title: "Always on top", state: note.isAlwaysOnTop ? .on : .off) { store.toggleAlwaysOnTop(id) })
        } else {
            window.append(.init(title: "Collapse note") { store.toggleNoteExpanded(id) })
            window.append(.init(title: "Detach note") { store.detachNote(id) })
        }
        // A plain submenu: a row of swatches can't be reached from the keyboard as easily.
        var colors = colors
        colors.isPalette = false
        window.append(colors)
        return [window] + more + [[.init(title: "Delete note…") { confirmDelete() }]]
    }

    /// Deleting a note also deletes its Markdown file, so a note with text asks first.
    func confirmDelete() {
        if note.secure != nil || !note.markdown.allSatisfy(\.isWhitespace) {
            let detail =
                note.secure != nil
                ? "Its text is removed from the Keychain too. This can’t be undone."
                : "Its Markdown file is deleted too. This can’t be undone."
            let choice = StowAlert.run(
                "Delete “\(note.boardTitle)”?", detail, buttons: ["Delete", "Cancel"], firstIsDestructive: true,
                appearance: appearance)
            guard choice == 0 else { return }
        }
        store.deleteNote(note.id)
    }

    /// Make plain note…: its secret becomes the note's text, in its Markdown file and in backups.
    private func confirmMakePlain() {
        let choice = StowAlert.run(
            "Make “\(note.boardTitle)” a plain note?",
            "Its hidden text moves out of the Keychain into its Markdown file, and backups include it.",
            buttons: ["Make plain", "Cancel"], appearance: appearance)
        guard choice == 0 else { return }
        let id = note.id
        Task { await store.makePlain(id) }
    }
}
