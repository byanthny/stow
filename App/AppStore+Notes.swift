import AppKit
import StowCore

/// Where the board shows the notes: under cards by card ID, in the Notes section, or hidden by an owner filter.
struct BoardNotes {
    var underCards: [ModuleItemKey: [NoteModel]] = [:]
    var listed: [NoteModel] = []
    var hiddenCount = 0
}

extension AppStore {
    @discardableResult func addNote(
        _ markdown: String = "", reference: PullRequestReference? = nil, link: NoteLink? = nil
    ) -> UUID {
        discardEmptyDraft()
        let note = NoteModel(Note(markdown: markdown, pullRequest: reference, link: link))
        notes.insert(note, at: 0)
        requestFocus(note.id)
        changed()
        return note.id
    }

    /// New secure note…: asks again, with what was typed still there, until it's saved or canceled.
    func newSecureNote(appearance: NSAppearance?) {
        guard canKeepSecrets() else { return }
        SecureNotePrompt.run(appearance: appearance) { answer in
            addSecureNote(title: answer.title, secret: answer.secret, expiry: answer.expiry) != nil
        }
    }

    /// Saves the secret, then makes the note; nil when the secret can't be saved.
    @discardableResult func addSecureNote(
        title: String, secret: String, expiry: SecureNoteExpiry, expiresAt: Date? = nil
    ) -> UUID? {
        guard canKeepSecrets() else { return nil }
        let now = Date.now
        let expires = expiresAt ?? expiry.expiry(from: now)
        let note = Note(secure: SecureNote(title: title, expiresAt: expires), createdAt: now, updatedAt: now)
        // The first secure note names the profile's secrets, and the name is saved with it.
        if base.secretScope == nil { base.secretScope = UUID() }
        do { try secrets.setSecret(secret, for: note.id) } catch {
            report(.notAdded)
            return nil
        }
        clearKeychainProblem()
        discardEmptyDraft()
        notes.insert(NoteModel(note), at: 0)
        requestFocus(note.id)
        changed()
        return note.id
    }

    /// Why a note's text couldn't go into the Keychain, or come out of it.
    enum KeychainProblem: String {
        case newerStow = "Update Stow to open this profile before keeping text in the Keychain."
        case needsRecovery = "Recover the saved data before keeping text in the Keychain."
        case notAdded = "The secure note couldn’t be saved to the Keychain."
        case notMadeSecure = "The note couldn’t be saved to the Keychain, so it stays as it was."
        case notCopied = "The note’s text couldn’t be read from the Keychain."
        case notMadePlain = "The note’s text couldn’t be read from the Keychain, so the note stays secure."
        case notDeleted = "The secure note’s text couldn’t be removed from the Keychain, so the note stays."
    }

    func report(_ problem: KeychainProblem) { noteFileMessage = problem.rawValue }

    /// Takes back what the Keychain refused, once it does what's asked.
    func clearKeychainProblem() {
        if let noteFileMessage, KeychainProblem(rawValue: noteFileMessage) != nil { self.noteFileMessage = nil }
    }

    /// Whether the name of the profile's secrets can be saved; until a recovery it can't.
    private func canKeepSecrets() -> Bool {
        if storageNeedsRecovery { report(needsNewerStow ? .newerStow : .needsRecovery) }
        return !storageNeedsRecovery
    }

    /// Makes a note secure, saving its text and link to the Keychain first.
    @discardableResult func makeSecure(_ id: UUID, title: String, expiry: SecureNoteExpiry) -> Bool {
        guard let note = note(id), note.secure == nil, !note.markdown.isEmpty, canKeepSecrets() else { return false }
        if base.secretScope == nil { base.secretScope = UUID() }
        do { try secrets.setSecret(textWithLink(note.markdown, link: note.link), for: id) } catch {
            report(.notMadeSecure)
            return false
        }
        clearKeychainProblem()
        madePlainIDs.remove(id)
        if draftNoteID == id { draftNoteID = nil }
        let now = Date.now
        note.secure = SecureNote(title: title, expiresAt: expiry.expiry(from: now))
        note.markdown = ""
        note.link = nil
        note.updatedAt = now
        changed()
        return true
    }

    /// Makes a secure note plain; its secret leaves the Keychain once the text is saved.
    @discardableResult func makePlain(_ id: UUID) async -> Bool {
        guard !isTerminating else { return false }
        guard let note = note(id), note.secure != nil, case .found(let secret) = secret(of: id) else {
            report(.notMadePlain)
            return false
        }
        clearKeychainProblem()
        note.secure = nil
        note.markdown = secret
        note.updatedAt = .now
        madePlainIDs.insert(id)
        changed()
        SecretClipboard.clear(noteID: id)
        _ = await flush()
        SecretClipboard.clear(noteID: id)
        return true
    }

    /// Takes the text of notes made plain out of the Keychain. Called once everything in memory is saved.
    func removeSecretsOfPlainNotes() {
        for id in madePlainIDs {
            do { try secrets.removeSecret(for: id) } catch {
                noteFileMessage = "The note is plain now, but the copy of its text in the Keychain couldn’t be removed."
            }
        }
        madePlainIDs = []
    }

    /// A secure note's secret. An expired note is deleted instead of read.
    func secret(of id: UUID) -> SecretLookup {
        guard let secure = note(id)?.secure else { return .missing }
        if secure.isExpired(at: .now) {
            removeExpiredSecureNotes()
            return .missing
        }
        do { return try secrets.secret(for: id).map(SecretLookup.found) ?? .missing } catch { return .unavailable }
    }

    /// Deletes secure notes whose time is up, with their secrets.
    func removeExpiredSecureNotes(now: Date = .now) {
        for note in notes where note.secure?.isExpired(at: now) == true { deleteNote(note.id) }
    }

    /// Starts an empty note ready for typing. It disappears again if it is left without text.
    @discardableResult func startNote() -> UUID {
        let id = addNote()
        draftNoteID = id
        return id
    }

    /// Removes the started note if nothing was typed into it, as if it had never been created.
    private func discardEmptyDraft(keeping kept: UUID? = nil) {
        guard let id = draftNoteID, id != kept else { return }
        draftNoteID = nil
        guard let note = note(id), note.markdown.isEmpty, !note.isDetached else { return }
        deleteNote(id)
    }

    func isNoteExpanded(_ id: UUID) -> Bool { expandedNoteIDs.contains(id) }

    func toggleNoteExpanded(_ id: UUID) {
        if expandedNoteIDs.contains(id) {
            expandedNoteIDs.remove(id)
            if id == draftNoteID { discardEmptyDraft() }
        } else {
            expandNote(id)
        }
    }

    private func expandNote(_ id: UUID) {
        discardEmptyDraft(keeping: id)
        expandedNoteIDs.insert(id)
        rememberOpened(id)
    }

    /// Makes the note the one the Note menu acts on and goes on from.
    func rememberOpened(_ id: UUID) { lastOpened = (id, visibleNotes.firstIndex { $0.id == id }) }

    /// Ends the focus request once a note's editor has focus, so it can't take the cursor back later.
    func focusTaken() { focusNoteID = nil }

    /// Opens the note in the section that holds it.
    func requestFocus(_ id: UUID) {
        expandNote(id)
        let section = sectionID(holding: id)
        if sectionIsCollapsed(section) { toggleSection(section) }
        focusNoteID = id
        focusRequestID = UUID()
    }

    func note(_ id: UUID) -> NoteModel? { notes.first { $0.id == id } }

    /// An edit from a view of `model`; once the store has dropped that model, it changes nothing.
    func edit(_ model: NoteModel, markdown: String) {
        guard !model.isRemoved, model.secure == nil else { return }
        editNote(model.id, markdown: markdown)
    }

    func editNote(_ id: UUID, markdown: String) {
        guard let note = note(id), note.markdown != markdown else { return }
        note.markdown = markdown
        note.updatedAt = .now
        // Typing into a started note keeps it.
        if id == draftNoteID, !markdown.isEmpty { draftNoteID = nil }
        changed()
    }

    func detachNote(_ id: UUID) {
        guard let note = note(id) else { return }
        if id == draftNoteID { draftNoteID = nil }
        note.isDetached = true
        changed()
        onDetach?(id)
    }

    /// The note becomes a standalone note. Its text and Markdown file stay as they are.
    func unlinkPullRequest(_ id: UUID) {
        guard let note = note(id), note.pullRequest != nil else { return }
        note.pullRequest = nil
        changed()
    }

    /// Links the note to a page or pull request, or with nil makes it a standalone note.
    func setLink(_ id: UUID, to link: NoteLink?) {
        guard let note = note(id), note.link != link else { return }
        note.link = link
        changed()
    }

    /// Moves a note past its neighbor in the Notes section, or to its top.
    func moveNote(_ id: UUID, _ move: NoteMove) {
        reorderNotes(noteOrder(notes.map(\.id), moving: id, move, listed: visibleNotes.map(\.id)))
    }

    /// Moves a note dropped onto another note to that note's place.
    func moveNote(_ id: UUID, onto target: UUID) {
        reorderNotes(noteOrder(notes.map(\.id), moving: id, onto: target))
    }

    /// The Notes section lists notes in `notes` order, which is also the order they're saved in.
    private func reorderNotes(_ order: [UUID]) {
        guard order != notes.map(\.id) else { return }
        let models = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        notes = order.compactMap { models[$0] }
        changed()
    }

    /// Copies the note's text with its link's address after it.
    func copyWithLink(_ id: UUID, to pasteboard: NSPasteboard = .general) {
        guard let note = note(id) else { return }
        pasteboard.clearContents()
        pasteboard.setString(textWithLink(note.markdown, link: note.link), forType: .string)
    }

    func closeDetachedNote(_ id: UUID) {
        guard !isTerminating, let note = note(id) else { return }
        note.isDetached = false
        changed()
    }

    func deleteNote(_ id: UUID) {
        if note(id)?.secure != nil {
            // The note stays until its secret is gone, so no secret is left behind without a note.
            do { try secrets.removeSecret(for: id) } catch {
                report(.notDeleted)
                return
            }
            clearKeychainProblem()
            SecretClipboard.clear(noteID: id)
        }
        deletedNoteIDs.insert(id)
        expandedNoteIDs.remove(id)
        for note in notes where note.id == id { note.markRemoved() }
        notes.removeAll { $0.id == id }
        let removed = base.extensionInstances.filter { $0.noteID == id }
        base.extensionInstances.removeAll { $0.noteID == id }
        for instance in removed {
            accessoryRuns.removeValue(forKey: instance.id)?.cancel()
            accessoryTokens[instance.id] = nil
            Task { await accessoryHost.cancel(instanceID: instance.id, moduleID: instance.moduleID) }
        }
        onDelete?(id)
        changed()
    }

    func toggleAlwaysOnTop(_ id: UUID) {
        guard let note = note(id) else { return }
        note.isAlwaysOnTop.toggle()
        changed()
        onDetach?(id)
    }

    /// Nil goes back to the theme's note color.
    func setColor(_ id: UUID, to color: NoteColor?) {
        guard let note = note(id), note.color != color else { return }
        note.color = color
        changed()
    }

    func saveFrame(_ frame: WindowFrame, noteID: UUID? = nil) {
        if let noteID, let note = note(noteID) {
            note.frame = frame
        } else if noteID == nil {
            boardFrame = frame
        }
        changed()
    }

    func saveFrame(_ frame: WindowFrame, moduleID: String) {
        moduleFrames[moduleID] = frame
        changed()
    }

    func pasteOutsideEditor(_ text: String) {
        guard text.utf8.count <= MarkdownTransfer.maximumNoteByteCount else { return StowAlert.noteTooLarge() }
        switch parsePaste(text) {
        case .pin(let reference, let note):
            pin(reference)
            if let note, !note.isEmpty {
                addNote(note, reference: reference)
            } else if !base.githubEnabled {
                // The pin's card shows only once GitHub is on.
                addNote(text)
            }
        case .linkedNote(let link, let note): addNote(note, link: .web(link))
        case .note(let markdown): addNote(markdown)
        }
    }

    func importMarkdown(_ sources: [String]) {
        guard !isRestoringBackup, !sources.isEmpty else { return }
        let imported = sources.map { Note(markdown: $0) }
        notes.insert(contentsOf: imported.map(NoteModel.init), at: 0)
        if let first = imported.first { requestFocus(first.id) }
        changed()
    }
}

/// What looking up a secure note's secret found.
enum SecretLookup: Equatable {
    case found(String)
    /// Not in this profile's Keychain on this Mac, or the note expired.
    case missing
    /// The Keychain refused, as when it is locked or access was denied.
    case unavailable

    var secret: String? {
        if case .found(let secret) = self { secret } else { nil }
    }
}
