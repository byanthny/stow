import AppKit
import StowCore

extension AppStore {
    func watchNotesFolder() async {
        notesWatcher?.stop()
        notesWatcher = nil
        if let notesPresenter { NSFileCoordinator.removeFilePresenter(notesPresenter) }
        notesDirectory = await repository.notesDirectory
        // A store stopped meanwhile watches nothing.
        guard !isStopped else { return }
        let files = repository.noteFiles
        let directory = notesDirectory
        let filesChanged: @Sendable () -> Void = { [weak self] in
            // Files as Stow last wrote or read them start no merge.
            guard !files.match(directory) else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped, !self.isTerminating, !self.isRestoringBackup else { return }
                self.changed()
            }
        }
        let presenter = NotesFolderPresenter(directory: notesDirectory, changed: filesChanged)
        notesPresenter = presenter
        NSFileCoordinator.addFilePresenter(presenter)
        do {
            notesWatcher = try NotesFolderWatcher(directory: notesDirectory, changed: filesChanged)
        } catch {
            noteFileMessage = "Stow can’t see changes from other apps right away. They show when you come back to Stow."
        }
    }

    func changed() {
        guard isLoaded, !isStopped, !isTerminating, !isRestoringBackup else { return }
        changeRevision &+= 1
        guard !storageNeedsRecovery else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(300))
                try Task.checkCancellation()
                _ = await self?.persist()
            } catch {}
        }
    }

    /// What to say when a profile's saved data doesn't open.
    func openingFailure(_ error: any Error) -> String {
        switch error as? StateError {
        case .unsupportedVersion where needsNewerStow:
            "A newer version of Stow saved this profile. Nothing was changed. Update Stow to open it. Notes you write here can’t be saved."
        case .notesMissing:
            "The notes folder is missing or was replaced, and some notes aren’t in it. Put it back and reopen Stow, or recover what’s there."
        case .unreadableNotes:
            "\(error.localizedDescription) Your notes are all still in the notes folder. Save the file as UTF-8 text, up to 8 MiB, and reopen Stow, or recover the other notes."
        default: "Stow couldn’t open its saved data, and left the file as it was. Choose Recover saved data… to keep a copy and start again."
        }
    }

    private func savingFailure(_ error: any Error) -> String {
        switch error as? StateError {
        case .unreadableNotes:
            "Nothing is being saved. \(error.localizedDescription) Save the file as UTF-8 text, up to 8 MiB, or move it out of the notes folder. Your changes are kept in memory."
        case .noteTooLarge:
            "Nothing is being saved. \(error.localizedDescription) Shorten or split it. Your changes are kept in memory."
        default:
            "Changes are in memory. Saving failed; check the notes folder, available space, and file permissions."
        }
    }

    /// A single task owns snapshot → disk merge → UI merge before the next snapshot is taken.
    /// Cancelling a debounce never cancels a write that has already started.
    func persist(allowDuringRestore: Bool = false) async -> Bool {
        // Nothing is saved before the profile loads, or once it stops and may have released its lock.
        guard isLoaded, !isStopped, !storageNeedsRecovery, !isRestoringBackup || allowDuringRestore else {
            return false
        }
        if let active = persistenceTask {
            let saved = await active.value
            if saved, persistedRevision != changeRevision { return await persist() }
            return saved
        }
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            defer { persistenceTask = nil }
            repeat {
                // A repository closed by a quit the person cancelled opens again before the next write.
                if let reopenTask { await reopenTask.value }
                // A store stopped between writes leaves the rest to its final save.
                guard !isStopped else { return false }
                let revision = changeRevision
                let snapshot = self.snapshot()
                let deletions = deletedNoteIDs
                do {
                    let result = try await repository.saveMerging(snapshot, deletedNoteIDs: deletions)
                    mergeLiveResult(result, snapshot: snapshot)
                    deletedNoteIDs.subtract(deletions)
                    persistedRevision = revision
                    if saveError != nil { saveError = nil }
                } catch {
                    saveError = savingFailure(error)
                    return false
                }
            } while persistedRevision != changeRevision
            // A quit's final save closes the repository, and a closed one answers without saving.
            if !isTerminating { removeSecretsOfPlainNotes() }
            return true
        }
        persistenceTask = task
        return await task.value
    }

    private func mergeLiveResult(_ result: LiveSaveResult, snapshot: AppState) {
        var previous: [UUID: Note] = [:]
        for note in snapshot.notes { previous[note.id] = note }
        for id in result.externallyDeletedIDs {
            guard let index = notes.firstIndex(where: { $0.id == id }), let original = previous[id] else {
                continue
            }
            // A note that turned secure during the save stays: its text is in the Keychain, not in the file.
            if notes[index].markdown == original.markdown, notes[index].secure == nil {
                notes.remove(at: index).markRemoved()
                base.extensionInstances.removeAll { $0.noteID == id }
                onDelete?(id)
                changeRevision &+= 1
            } else {
                noteFileMessage = "Another app deleted a note’s file while you were typing. Your text is kept."
            }
        }
        for incoming in result.state.notes {
            if let note = note(incoming.id) {
                guard let original = previous[incoming.id] else { continue }
                if note.markdown == original.markdown, note.secure == nil {
                    if incoming.markdown != original.markdown {
                        note.markdown = incoming.markdown
                        note.updatedAt = incoming.updatedAt
                        // One more save tells the repository the board has this text, so what's typed next is no conflict.
                        changeRevision &+= 1
                    }
                } else if incoming.markdown != original.markdown, incoming.markdown != note.markdown {
                    // Text written outside while the note turned secure is kept as a secure note of its own.
                    if note.secure != nil,
                        addSecureNote(
                            title: "Outside edit", secret: incoming.markdown, expiry: .never,
                            expiresAt: note.secure?.expiresAt) != nil
                    {
                        noteFileMessage = "A note changed outside Stow as it turned secure. Its outside text is a secure note too."
                        continue
                    }
                    let preserved = Note(markdown: incoming.markdown, link: incoming.link)
                    notes.append(NoteModel(preserved))
                    conflictNoteIDs.insert(preserved.id)
                    changeRevision &+= 1
                    noteFileMessage =
                        "Another app changed a note while you were typing. Both versions are kept as notes."
                }
            } else if previous[incoming.id] == nil, !deletedNoteIDs.contains(incoming.id) {
                notes.append(NoteModel(incoming))
            }
        }
        if !result.conflictNoteIDs.isEmpty {
            conflictNoteIDs.formUnion(result.conflictNoteIDs)
            noteFileMessage = "Another app changed a note while you were typing. Both versions are kept as notes."
        }
    }

    /// The final save at quit. It closes the repository when it succeeds.
    func terminationSave() -> Task<Bool, Never> {
        isTerminating = true
        saveTask?.cancel()
        let snapshot = self.snapshot()
        let deletions = deletedNoteIDs
        let (madePlain, secrets) = (madePlainIDs, secrets)
        let writer = repository
        let reopening = reopenTask
        // An empty state saved before the profile loads would delete its notes.
        let blocked = !isLoaded || storageNeedsRecovery || isRestoringBackup || isStopped
        // Saved data that didn't open stays as it is, so without changes since there is nothing to lose.
        let losesNothing = storageNeedsRecovery && recoveryTask == nil && changeRevision == persistedRevision
        let save = Task.detached {
            guard !blocked else { return losesNothing }
            // A quit cancelled before this one may still be reopening the repository.
            await reopening?.value
            do {
                try await writer.saveAndClose(snapshot, deletedNoteIDs: deletions)
                for id in madePlain { try? secrets.removeSecret(for: id) }
                return true
            } catch { return false }
        }
        terminationTask = save
        return save
    }

    /// Undoes a quit the person cancelled, so edits save again.
    func cancelTermination() {
        isTerminating = false
        guard let save = terminationTask else { return }
        terminationTask = nil
        let writer = repository
        reopenTask = Task.detached { [weak self] in
            guard await save.value else { return }
            await writer.reopen()
            // Merges what the final save read and the board never got.
            await self?.changed()
        }
    }

    func flush() async -> Bool {
        saveTask?.cancel()
        return await persist()
    }

    /// The last write of a closing profile, after `stop()` and any write still running.
    func saveAndClose() async -> Bool {
        if let restoreTask { _ = await restoreTask.value }
        if let recoveryTask { await recoveryTask.value }
        if let persistenceTask { _ = await persistenceTask.value }
        if let reopenTask { await reopenTask.value }
        guard isStopped, isLoaded, !storageNeedsRecovery, !isRestoringBackup else { return false }
        do {
            try await repository.saveAndClose(snapshot(), deletedNoteIDs: deletedNoteIDs)
            removeSecretsOfPlainNotes()
            return true
        } catch { return false }
    }

    /// Transfers reconcile live files before taking a single in-memory snapshot. While saving fails, what is in memory
    /// can still be carried out of Stow, and `saveError` says so.
    func portableSnapshot() async throws -> AppState {
        let saved = await flush()
        guard saved || (isLoaded && !isStopped && !storageNeedsRecovery), !isRestoringBackup else {
            throw DataTransferFileError.cannotSynchronize
        }
        return snapshot()
    }

    /// Backs up unreadable saved data, then opens what can be read or starts fresh. A closing profile waits for it to finish.
    func recoverState() async {
        guard !isStopped, recoveryTask == nil else { return }
        let recovery = Task { await recover() }
        recoveryTask = recovery
        defer { recoveryTask = nil }
        await recovery.value
    }

    private func recover() async {
        guard !isStopped else { return }
        do {
            let recovery = try await repository.recoverByBackingUp()
            let readable = recovery.state
            if let readable { adoptRecovered(readable) }
            storageNeedsRecovery = false
            clearKeychainProblem()
            _ = await flush()
            await watchNotesFolder()
            noteFileMessage = whatMoved(in: recovery) ?? noteFileMessage
            guard readable != nil else { return }
            configureGitHub()
            onRestoreWindows?()
        } catch {
            saveError =
                "Recovery couldn’t make a backup, so nothing was changed. Check the available space and that no note file is locked, then try again."
        }
    }

    /// Where a recovery put what it couldn't read.
    private func whatMoved(in recovery: StateRecovery) -> String? {
        let moved = [recovery.state == nil ? recovery.backup : nil, recovery.notesBackup].compactMap { $0?.lastPathComponent }
        guard !moved.isEmpty else { return nil }
        let others = recovery.otherNotes.map(\.lastPathComponent)
        return "What Stow couldn’t read is in \(moved.formatted(.list(type: .and))), in the same folder as your notes folder."
            + (others.isEmpty ? "" : " Notes from a restored backup are in \(others.formatted(.list(type: .and))).")
    }

    /// Shows what a recovery read, with the notes written since. A store stopped meanwhile needs it for its final save.
    private func adoptRecovered(_ state: AppState) {
        let written = notes
        notes = []
        adopt(state)
        notes.append(contentsOf: written)
        if isArrival { base = base.preparedForArrival(keepingSecretScope: arrivalKeepsSecrets) }
        offersGitHubSetup = false
        theme.apply(base.appearance)
        if !base.boardLayout.notesStartCollapsed { expandedNoteIDs = Set(notes.map(\.id)) }
    }

    /// Replaces the profile's notes and settings with a backup. A closing profile waits for it to finish.
    func restoreBackup(_ replacement: AppState) async -> Bool {
        guard restoreTask == nil else { return false }
        let restore = Task { await replaceState(with: replacement) }
        restoreTask = restore
        defer { restoreTask = nil }
        return await restore.value
    }

    private func replaceState(with replacement: AppState) async -> Bool {
        guard !isRestoringBackup, !isTerminating, !isStopped, !needsNewerStow,
            (try? StowBackup.encode(replacement)) != nil
        else { return false }
        // What opens from the saved data has this Mac's settings and the name of its secure notes' secrets.
        var recovered: String?
        if storageNeedsRecovery {
            await recoverState()
            guard !storageNeedsRecovery, !isTerminating, !isStopped else { return false }
            recovered = noteFileMessage
        }
        isRestoringBackup = true
        sessionGeneration += 1
        cancelDetails()
        for (id, run) in moduleRuns {
            await modules.cancel(moduleID: id, instanceID: run.instanceID)
            run.isRefreshing = false
        }
        githubClient = nil
        for task in accessoryRuns.values { task.cancel() }
        accessoryRuns.removeAll()
        accessoryTokens.removeAll()
        defer {
            isRestoringBackup = false
            configureGitHub()
        }
        saveTask?.cancel()
        if let active = persistenceTask { _ = await active.value }
        if !storageNeedsRecovery, !(await persist(allowDuringRestore: true)) { return false }
        // A profile stopped while this waited writes nothing more.
        guard !isStopped else { return false }
        // Preserve the current in-memory version as well as the repository's original files.
        do {
            let folder = stateURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            let backup = folder.appendingPathComponent("pre-restore-\(UUID().uuidString).stowbackup")
            try DataTransferFiles.writePrivateAtomically(StowBackup.encode(snapshot()), to: backup)
            // A received backup never chooses this Mac's GitHub CLI or turns GitHub access on.
            let result = try await repository.restore(replacement.keepingMachineLocalSettings(from: snapshot()))
            sessionGeneration += 1
            cancelDetails()
            for task in accessoryRuns.values { task.cancel() }
            accessoryRuns.removeAll()
            accessoryTokens.removeAll()
            accessoryResults.removeAll()
            adopt(result.state)
            for run in moduleRuns.values { run.forget() }
            deletedNoteIDs.removeAll()
            conflictNoteIDs.removeAll()
            noteFileMessage = recovered
            storageNeedsRecovery = false
            saveError = nil
            changeRevision &+= 1
            persistedRevision = changeRevision
            theme.apply(base.appearance)
            await watchNotesFolder()
            onRestoreWindows?()
            return true
        } catch {
            saveError = "The backup could not be restored. Your previous files and in-memory notes have been kept."
            return false
        }
    }
}
