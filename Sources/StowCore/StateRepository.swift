import Foundation

public enum StateError: Error, LocalizedError, Equatable, Sendable {
    case unreadable
    case corrupt
    case unsupportedVersion(Int)
    case recoveryRequired
    case unwritable
    case recoveryFailed
    case notesMissing
    /// Note files, by name, that aren't UTF-8 text, are too large, or can't be read.
    case unreadableNotes([String])
    case noteTooLarge

    public var errorDescription: String? {
        switch self {
        case .unreadable:
            return "Stow could not read its saved state or Markdown files. The originals have been preserved."
        case .corrupt: return "Stow found invalid saved state or Markdown text. The originals have been preserved."
        case .unsupportedVersion(let version):
            return "This saved state uses unsupported version \(version). The original file has been preserved."
        case .recoveryRequired: return "Stow won’t save over data it couldn’t read. Choose Recover saved data… to keep a copy and start again."
        case .unwritable: return "Stow could not save state. Check access to the storage folder."
        case .recoveryFailed: return "Stow could not back up the saved state. The originals have been preserved."
        case .notesMissing: return "The notes folder is missing or was replaced, and some notes aren't in it."
        case .unreadableNotes(let names):
            let shown = names.prefix(3).joined(separator: ", ")
            return "Stow can’t read \(shown)\(names.count > 3 ? " and \(names.count - 3) more" : "")."
        case .noteTooLarge: return "A note is over 8 MiB."
        }
    }
}

/// What an explicit recovery kept: where the index was copied or moved, where note files were moved, and the state
/// read from it, or nil when nothing could be read and Stow starts fresh.
public struct StateRecovery: Equatable, Sendable {
    public var backup: URL?
    public var notesBackup: URL?
    public var state: AppState?
    /// Notes folders from restored backups, newest first, when the index that says which one was in use can't be read.
    public var otherNotes: [URL] = []
}

/// The JSON index holds metadata; UUID.md files are the canonical, unmodified Markdown sources.
public actor StateRepository {
    public static var defaultURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("Stow", isDirectory: true).appendingPathComponent("state.json")
    }
    private struct SourceAdoption {
        var caller: Data
        var note: Note
    }
    private struct DiskState: Codable {
        var schemaVersion = 2
        var metadata: AppState
        var notesDirectoryName: String?
        /// Tells the notes folder from one put in its place while Stow was closed.
        var notesDirectoryInode: UInt64?
    }
    private let url: URL
    public private(set) var notesDirectory: URL
    /// The notes folder's managed files as this repository last wrote or read them.
    public nonisolated let noteFiles = NoteFileSignatures()
    /// Whether the last load found a saved index. False for a new installation.
    public private(set) var foundSavedIndex = false
    private var hasLoaded = false
    private var expectsNotesDirectory = false
    /// The notes folder that the last load, save, or restore read or made.
    private var notesDirectoryIdentity: FolderIdentity?
    /// The notes folder went missing or was replaced. Until a save works, a missing file doesn't mean a deleted note.
    private var notesDirectoryWentMissing = false
    private var requiresRecovery = false
    private var isClosed = false
    private var baselines: [UUID: Data] = [:]
    private var baselineNotes: [UUID: Note] = [:]
    private var locations: [UUID: URL] = [:]
    private var retainedNotes: [UUID: Note] = [:]
    private var unacknowledgedAdoptions: [UUID: SourceAdoption] = [:]
    private var deletionBaselines: [UUID: Data] = [:]
    /// What files held before the notes folder went missing, for notes changed or deleted until it was back.
    private var staleSources: [UUID: Data] = [:]
    private var migrationSource: Data?
    private var migrationIDs = Set<UUID>()
    private var migrationBackup: URL?
    /// A schema 1 index, kept until its first save as schema 2 has copied it beside the index.
    private var schema1Source: Data?
    private var schema1Backup: URL?
    private var lastState: AppState?

    public init(url: URL) {
        self.url = url
        self.notesDirectory = url.deletingLastPathComponent().appendingPathComponent("notes", isDirectory: true)
    }

    public func noteFileURL(id: UUID) -> URL {
        locations[id] ?? notesDirectory.appendingPathComponent("\(id.uuidString).md")
    }

    public func load() async throws -> AppState { try loadState() }

    /// The state an index holds, whether it is the old one with the text inside, and its notes folder's inode.
    private func readIndex(_ data: Data) throws -> (state: AppState, legacy: Bool, inode: UInt64?) {
        struct Version: Decodable { var schemaVersion: Int }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        /// Refuses a newer version's index, keeping the notes folder it names if that can be read.
        func newer(_ version: Int) -> StateError {
            struct Folder: Decodable { var notesDirectoryName: String }
            if let name = try? decoder.decode(Folder.self, from: data).notesDirectoryName, Self.validDirectoryName(name) {
                notesDirectory = url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
            }
            return .unsupportedVersion(version)
        }
        switch try decoder.decode(Version.self, from: data).schemaVersion {
        case 1:
            let state = try decoder.decode(AppState.self, from: data)
            migrationSource = data
            migrationIDs = Set(state.notes.map(\.id))
            return (state, true, nil)
        case 2:
            struct Inner: Decodable {
                struct Metadata: Decodable { var schemaVersion: Int }
                var metadata: Metadata
            }
            let innerVersion = try decoder.decode(Inner.self, from: data).metadata.schemaVersion
            // A newer version may have moved keys this one needs, so its number is read first.
            guard innerVersion <= AppState.currentVersion else { throw newer(innerVersion) }
            if innerVersion == 1 { schema1Source = data }
            let diskState = try decoder.decode(DiskState.self, from: data)
            let directoryName = diskState.notesDirectoryName ?? "notes"
            guard Self.validDirectoryName(directoryName) else { throw StateError.corrupt }
            notesDirectory = url.deletingLastPathComponent().appendingPathComponent(directoryName, isDirectory: true)
            let state = diskState.metadata
            guard state.schemaVersion == AppState.currentVersion else {
                throw StateError.unsupportedVersion(state.schemaVersion)
            }
            guard state.notes.allSatisfy({ $0.markdown.isEmpty }) else { throw StateError.corrupt }
            return (state, false, diskState.notesDirectoryInode)
        case let version: throw newer(version)
        }
    }

    private func loadState(withoutMissingNotes: Bool = false) throws -> AppState {
        guard !requiresRecovery else { throw StateError.recoveryRequired }
        do {
            let data = try LiveNoteIO.read(url, maximumBytes: LiveNoteIO.maximumIndexBytes)
            foundSavedIndex = data != nil
            let (index, legacy, savedInode) = try data.map(readIndex) ?? (AppState(), false, nil)
            var state = index
            let identity = FolderIdentity(at: notesDirectory)
            let directoryExists = try LiveNoteIO.exists(notesDirectory)
            if data != nil && !legacy && !directoryExists && !withoutMissingNotes { throw StateError.notesMissing }
            let wasReplaced = savedInode != nil && savedInode != identity?.inode
            let files = try LiveNoteIO.files(in: notesDirectory)
            var loaded: [Note] = []
            var seen = Set<UUID>()
            var newBaselines: [UUID: Data] = [:]
            var signatures: [String: FileSignature] = [:]
            var unreadable: [String] = []
            for var note in state.notes {
                guard seen.insert(note.id).inserted else { throw StateError.corrupt }
                let sourceURL = files[note.id] ?? notesDirectory.appendingPathComponent("\(note.id.uuidString).md")
                let read: LiveNoteIO.NoteFile?
                do { read = try LiveNoteIO.readNote(sourceURL) } catch {
                    unreadable.append(sourceURL.lastPathComponent)
                    continue
                }
                if let read {
                    let bytes = read.data
                    signatures[sourceURL.lastPathComponent] = read.signature
                    let externalSource = read.source
                    if legacy, Data(note.markdown.utf8) != bytes {
                        // The file holds another text: keep the saved one here and the file's as a copy.
                        var copy = note
                        copy.id = UUID()
                        copy.markdown = externalSource
                        copy.isDetached = false
                        copy.frame = nil
                        copy.secure = nil
                        loaded.append(copy)
                        newBaselines[copy.id] = bytes
                        migrationIDs.insert(copy.id)
                    } else {
                        note.markdown = externalSource
                    }
                    newBaselines[note.id] = bytes
                } else if legacy {
                    let bytes = Data(note.markdown.utf8)
                    guard bytes.count <= MarkdownTransfer.maximumNoteByteCount else { throw StateError.corrupt }
                    newBaselines[note.id] = bytes
                } else if note.secure != nil {
                    // A secure note's file is always empty, so a missing one is written again.
                    note.markdown = ""
                } else if wasReplaced && !withoutMissingNotes {
                    throw StateError.notesMissing
                } else {
                    continue
                }
                loaded.append(note)
            }
            for (id, file) in files.sorted(by: { $0.key.uuidString < $1.key.uuidString }) where !seen.contains(id) {
                do {
                    guard let read = try LiveNoteIO.readNote(file) else { continue }
                    signatures[file.lastPathComponent] = read.signature
                    loaded.append(Note(id: id, markdown: read.source))
                    newBaselines[id] = read.data
                } catch { unreadable.append(file.lastPathComponent) }
            }
            guard unreadable.isEmpty else { throw StateError.unreadableNotes(unreadable.sorted()) }
            state.notes = loaded
            baselines = newBaselines
            baselineNotes = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
            locations = files
            lastState = state
            expectsNotesDirectory = try LiveNoteIO.exists(notesDirectory)
            notesDirectoryIdentity = identity
            notesDirectoryWentMissing = false
            staleSources = [:]
            hasLoaded = true
            noteFiles.replace(with: signatures)
            return state
        } catch let error as StateError {
            requiresRecovery = true
            noteFiles.replace(with: [:])
            throw error
        } catch {
            requiresRecovery = true
            noteFiles.replace(with: [:])
            throw StateError.corrupt
        }
    }

    public func save(_ state: AppState) async throws {
        guard !isClosed else { return }
        _ = try saveState(state, deletedNoteIDs: [])
    }

    public func saveMerging(_ state: AppState, deletedNoteIDs: Set<UUID> = []) async throws -> LiveSaveResult {
        guard !isClosed else { return LiveSaveResult(state: lastState ?? state) }
        return try saveState(state, deletedNoteIDs: deletedNoteIDs)
    }

    /// No suspension occurs between the final merged write and closing the writer.
    public func saveAndClose(_ state: AppState, deletedNoteIDs: Set<UUID> = []) async throws {
        guard !isClosed else { return }
        _ = try saveState(state, deletedNoteIDs: deletedNoteIDs)
        isClosed = true
    }

    /// Makes the writer usable again after `saveAndClose`, for a profile that is opened again.
    public func reopen() { isClosed = false }

    private func saveState(_ incoming: AppState, deletedNoteIDs: Set<UUID>) throws -> LiveSaveResult {
        guard !requiresRecovery else { throw StateError.recoveryRequired }
        if !hasLoaded { _ = try loadState() }
        guard incoming.schemaVersion == AppState.currentVersion else {
            throw StateError.unsupportedVersion(incoming.schemaVersion)
        }
        // A failed save clears the record.
        var signatures: [String: FileSignature] = [:]
        var recorded = false
        defer { if !recorded { noteFiles.replace(with: [:]) } }
        var result = incoming
        var conflictIDs: [UUID] = []
        var externallyDeletedIDs: [UUID] = []
        var pendingRetained = retainedNotes
        var pendingAdoptions = unacknowledgedAdoptions
        var pendingDeletions = deletionBaselines
        let incomingIDs = Set(incoming.notes.map(\.id))
        guard incomingIDs.count == incoming.notes.count else { throw StateError.corrupt }
        for id in incomingIDs { pendingRetained.removeValue(forKey: id) }
        for id in deletedNoteIDs { pendingRetained.removeValue(forKey: id) }
        var removedIDs = Set(baselineNotes.keys).subtracting(incomingIDs).subtracting(pendingRetained.keys)
            .union(deletedNoteIDs)
        for id in removedIDs { pendingAdoptions.removeValue(forKey: id) }
        var candidates = incoming.notes.filter { !deletedNoteIDs.contains($0.id) }
        candidates.append(contentsOf: pendingRetained.values.sorted { $0.id.uuidString < $1.id.uuidString })
        let currentFiles: [UUID: URL]
        var diskData: [UUID: Data] = [:]
        var pendingStale = staleSources
        var identity = FolderIdentity(at: notesDirectory)
        do {
            let directoryExists = try LiveNoteIO.exists(notesDirectory)
            if expectsNotesDirectory && !directoryExists {
                notesDirectoryWentMissing = true
                throw StateError.unreadable
            }
            currentFiles = try LiveNoteIO.files(in: notesDirectory)
            // Validate every managed file before writing any metadata or source.
            var unreadable: [String] = []
            for (id, file) in currentFiles {
                do {
                    guard let read = try LiveNoteIO.readNote(file) else { continue }
                    diskData[id] = read.data
                    signatures[file.lastPathComponent] = read.signature
                } catch { unreadable.append(file.lastPathComponent) }
            }
            guard unreadable.isEmpty else { throw StateError.unreadableNotes(unreadable.sorted()) }
            // Replaced since the last save, or during these reads.
            if expectsNotesDirectory,
                identity != notesDirectoryIdentity || identity != FolderIdentity(at: notesDirectory)
            {
                notesDirectoryWentMissing = true
            }
        } catch {
            // Nothing is written yet, so the next save may succeed once the folder is right again.
            throw (error as? StateError) ?? StateError.unreadable
        }
        let candidateIDs = Set(candidates.map(\.id))
        for id in currentFiles.keys.sorted(by: { $0.uuidString < $1.uuidString })
        where !candidateIDs.contains(id) && !removedIDs.contains(id) {
            guard let data = diskData[id] else { continue }
            // The old file of a note deleted while the folder was away came back.
            if pendingStale[id] == data {
                pendingStale[id] = nil
                removedIDs.insert(id)
                continue
            }
            let note = Note(id: id, markdown: try LiveNoteIO.source(data))
            candidates.append(note)
            pendingRetained[id] = note
        }
        var merged: [Note] = []
        // Copies of text another app wrote: the note each came from and the file's bytes.
        var copied: [UUID: (original: UUID, disk: Data)] = [:]
        let now = Date.now
        for var note in candidates {
            let originalLocal = Data(note.markdown.utf8)
            var local = originalLocal
            // Text adopted into a note that has since become secure is its secret now, so it isn't kept as a copy.
            if note.secure != nil { pendingAdoptions.removeValue(forKey: note.id) }
            let priorAdoption = pendingAdoptions[note.id]
            if let adoption = priorAdoption {
                if local == Data(adoption.note.markdown.utf8) {
                    pendingAdoptions.removeValue(forKey: note.id)
                } else if local == adoption.caller {
                    // This caller still holds the pre-adoption snapshot (including a quit capture).
                    note.markdown = adoption.note.markdown
                    local = Data(note.markdown.utf8)
                } else {
                    // A genuinely new local edit raced the UI's adoption acknowledgement.
                    var copy = adoption.note
                    copy.id = UUID()
                    copy.createdAt = now
                    copy.updatedAt = now
                    copy.isDetached = false
                    copy.frame = nil
                    merged.append(copy)
                    pendingRetained[copy.id] = copy
                    conflictIDs.append(copy.id)
                    pendingAdoptions.removeValue(forKey: note.id)
                }
            }
            guard local.count <= MarkdownTransfer.maximumNoteByteCount else { throw StateError.noteTooLarge }
            let baseline = baselines[note.id] ?? pendingDeletions[note.id]
            var disk = diskData[note.id]
            if disk == nil, migrationSource != nil, migrationIDs.contains(note.id) { disk = baseline }
            // The file the note had before the folder went missing came back over its newer text.
            let isStale = disk != nil && disk == pendingStale[note.id]
            if isStale { pendingStale[note.id] = nil }
            if let baseline {
                // A secure note's file is always empty, so a missing one is written again, as on load.
                if disk == nil, note.secure == nil, !notesDirectoryWentMissing {
                    if local == baseline {
                        externallyDeletedIDs.append(note.id)
                        pendingDeletions[note.id] = baseline
                        pendingRetained.removeValue(forKey: note.id)
                        pendingAdoptions.removeValue(forKey: note.id)
                        continue
                    }
                    // The external file was deleted while this note had unsaved edits. Keep those edits.
                    conflictIDs.append(note.id)
                } else if disk != baseline, let disk, !(isStale && note.secure != nil) {
                    // Text another app wrote into a secure note's file is kept as a plain note of its own.
                    if local == baseline, note.secure == nil, !isStale {
                        note.markdown = try LiveNoteIO.source(disk)
                        note.updatedAt = now
                        let caller = priorAdoption?.caller == originalLocal ? priorAdoption!.caller : originalLocal
                        pendingAdoptions[note.id] = SourceAdoption(caller: caller, note: note)
                    } else if local != disk {
                        var copy = note
                        copy.id = UUID()
                        copy.markdown = try LiveNoteIO.source(disk)
                        copy.createdAt = now
                        copy.updatedAt = now
                        copy.isDetached = false
                        copy.frame = nil
                        copy.secure = nil
                        merged.append(copy)
                        copied[copy.id] = (note.id, disk)
                        pendingRetained[copy.id] = copy
                        conflictIDs.append(copy.id)
                    }
                }
            } else if let disk, disk != local {
                var copy = note
                copy.id = UUID()
                copy.markdown = try LiveNoteIO.source(disk)
                copy.createdAt = now
                copy.updatedAt = now
                copy.isDetached = false
                copy.frame = nil
                copy.secure = nil
                merged.append(copy)
                copied[copy.id] = (note.id, disk)
                pendingRetained[copy.id] = copy
                conflictIDs.append(copy.id)
            }
            pendingDeletions.removeValue(forKey: note.id)
            merged.append(note)
        }
        for id in pendingDeletions.keys where !incomingIDs.contains(id) { pendingDeletions.removeValue(forKey: id) }
        if notesDirectoryWentMissing {
            let changed = merged.filter { baselines[$0.id] != Data($0.markdown.utf8) }.map(\.id)
            for id in removedIDs.union(changed) where diskData[id] == nil { pendingStale[id] = baselines[id] }
        }
        do {
            try LiveNoteIO.ensureDirectory(url.deletingLastPathComponent())
            try LiveNoteIO.ensureDirectory(notesDirectory)
        } catch { throw StateError.unwritable }
        let folder = FolderIdentity(at: notesDirectory)
        // Files read before the folder was replaced aren't in this one.
        guard identity == nil || identity == folder else {
            notesDirectoryWentMissing = true
            throw StateError.unreadable
        }
        identity = folder
        result.notes = merged
        var metadata = result
        for index in metadata.notes.indices { metadata.notes[index].markdown = "" }
        let indexData: Data
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            indexData = try encoder.encode(
                DiskState(
                    metadata: metadata, notesDirectoryName: notesDirectory.lastPathComponent,
                    notesDirectoryInode: identity?.inode))
            guard indexData.count <= LiveNoteIO.maximumIndexBytes else { throw StateError.unwritable }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            _ = try decoder.decode(DiskState.self, from: indexData)
        } catch { throw StateError.unwritable }
        do {
            if let migrationSource, migrationBackup == nil {
                let backup = url.appendingPathExtension("v1-\(UUID().uuidString).backup")
                try LiveNoteIO.write(migrationSource, to: backup, replace: false)
                migrationBackup = backup
            }
            if let schema1Source, schema1Backup == nil {
                let backup = url.appendingPathExtension("schema1-\(UUID().uuidString).backup")
                try LiveNoteIO.write(schema1Source, to: backup, replace: false)
                schema1Backup = backup
            }
            func writeFiles(of notes: [Note]) throws {
                for note in notes {
                    let data = Data(note.markdown.utf8)
                    // Skip unchanged files, preserving external editor replacement/mtime information.
                    let target = currentFiles[note.id] ?? noteFileURL(id: note.id)
                    if diskData[note.id] != data {
                        try LiveNoteIO.write(data, to: target, expectedData: diskData[note.id], checkExpected: true) {
                            noteFiles.record($0, for: target)
                            signatures[target.lastPathComponent] = $0
                        }
                        // If a later step fails, the next save knows this file as Stow's own.
                        baselines[note.id] = data
                        // Nor does it copy the same outside text again.
                        if let copy = copied[note.id] { baselines[copy.original] = copy.disk }
                    }
                }
            }
            try writeFiles(of: merged.filter { $0.secure == nil })
            try LiveNoteIO.write(indexData, to: url)
            // A secure note's file is emptied only once the index says where its text went.
            try writeFiles(of: merged.filter { $0.secure != nil })
            // Deletions are last: a failed metadata write never destroys note source.
            for id in removedIDs {
                guard let file = currentFiles[id] else { continue }
                let signature = signatures.removeValue(forKey: file.lastPathComponent)
                noteFiles.record(nil, for: file)
                do { try LiveNoteIO.remove(file) } catch {
                    // Everything else is saved. The next save tries again.
                    signatures[file.lastPathComponent] = signature
                    pendingStale[id] = diskData[id]
                }
            }
        } catch { throw StateError.unwritable }
        noteFiles.replace(with: signatures)
        recorded = true
        baselines = Dictionary(uniqueKeysWithValues: merged.map { ($0.id, Data($0.markdown.utf8)) })
        baselineNotes = Dictionary(uniqueKeysWithValues: merged.map { ($0.id, $0) })
        locations = currentFiles
        retainedNotes = pendingRetained
        unacknowledgedAdoptions = pendingAdoptions
        deletionBaselines = pendingDeletions
        staleSources = pendingStale
        migrationSource = nil
        migrationIDs = []
        schema1Source = nil
        lastState = result
        expectsNotesDirectory = true
        notesDirectoryIdentity = identity
        notesDirectoryWentMissing = false
        return LiveSaveResult(state: result, conflictNoteIDs: conflictIDs, externallyDeletedIDs: externallyDeletedIDs)
    }

    private static func validDirectoryName(_ name: String) -> Bool {
        if name == "notes" { return true }
        guard name.hasPrefix("notes-") else { return false }
        let identifier = String(name.dropFirst(6))
        return identifier.count == 36 && UUID(uuidString: identifier) != nil
    }

    /// Publishes a fully written replacement folder through one atomic index rename.
    /// The previous index and source folder remain available as pre-restore backups.
    public func restore(_ state: AppState) async throws -> LiveSaveResult {
        guard state.schemaVersion == AppState.currentVersion else {
            throw StateError.unsupportedVersion(state.schemaVersion)
        }
        guard Set(state.notes.map(\.id)).count == state.notes.count,
            state.notes.allSatisfy({ $0.markdown.utf8.count <= MarkdownTransfer.maximumNoteByteCount })
        else {
            throw StateError.corrupt
        }
        var metadata = state
        for index in metadata.notes.indices { metadata.notes[index].markdown = "" }
        let newDirectory = url.deletingLastPathComponent()
            .appendingPathComponent("notes-\(UUID().uuidString)", isDirectory: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data: Data
        var committed = false
        var identity: FolderIdentity?
        defer { if !committed { try? FileManager.default.removeItem(at: newDirectory) } }
        do {
            try state.appearance.validated()
            try LiveNoteIO.ensureDirectory(url.deletingLastPathComponent())
            try LiveNoteIO.ensureDirectory(newDirectory)
            identity = FolderIdentity(at: newDirectory)
            data = try encoder.encode(
                DiskState(
                    metadata: metadata, notesDirectoryName: newDirectory.lastPathComponent,
                    notesDirectoryInode: identity?.inode))
            guard data.count <= LiveNoteIO.maximumIndexBytes else { throw StateError.unwritable }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            _ = try decoder.decode(DiskState.self, from: data)
        } catch { throw StateError.unwritable }
        var signatures: [String: FileSignature] = [:]
        do {
            for note in state.notes {
                let file = newDirectory.appendingPathComponent("\(note.id.uuidString).md")
                try LiveNoteIO.write(Data(note.markdown.utf8), to: file, replace: false) {
                    signatures[file.lastPathComponent] = $0
                }
            }
            if let oldIndex = try LiveNoteIO.read(url, maximumBytes: LiveNoteIO.maximumIndexBytes) {
                let backup = url.appendingPathExtension("before-restore-\(UUID().uuidString)")
                try LiveNoteIO.write(oldIndex, to: backup, replace: false)
            }
            try LiveNoteIO.write(data, to: url)
            committed = true
        } catch { throw (error as? StateError) ?? StateError.unwritable }
        notesDirectory = newDirectory
        noteFiles.replace(with: signatures)
        expectsNotesDirectory = true
        notesDirectoryIdentity = identity
        notesDirectoryWentMissing = false
        baselines = Dictionary(uniqueKeysWithValues: state.notes.map { ($0.id, Data($0.markdown.utf8)) })
        baselineNotes = Dictionary(uniqueKeysWithValues: state.notes.map { ($0.id, $0) })
        locations = Dictionary(
            uniqueKeysWithValues: state.notes.map {
                ($0.id, newDirectory.appendingPathComponent("\($0.id.uuidString).md"))
            })
        retainedNotes = [:]
        unacknowledgedAdoptions = [:]
        deletionBaselines = [:]
        staleSources = [:]
        migrationSource = nil
        migrationIDs = []
        migrationBackup = nil
        schema1Source = nil
        schema1Backup = nil
        requiresRecovery = false
        hasLoaded = true
        isClosed = false
        lastState = state
        return LiveSaveResult(state: state)
    }

    /// Explicit recovery. An index that reads is copied to a backup and keeps its settings, its secure notes, and
    /// each note whose file reads. Otherwise the index and the notes folder move to backups before starting fresh.
    @discardableResult public func recoverByBackingUp() async throws -> StateRecovery {
        if let recovery = try recoverReadableIndex() { return recovery }
        let suffix = "backup-\(UUID().uuidString)"
        var backup: URL?
        var movedIndex = false
        var notesBackup: URL?
        do {
            if try LiveNoteIO.exists(url) {
                let target = url.appendingPathExtension(suffix)
                try FileManager.default.moveItem(at: url, to: target)
                backup = target
                movedIndex = true
            }
            if try LiveNoteIO.exists(notesDirectory) {
                let target = notesDirectory.appendingPathExtension(suffix)
                try FileManager.default.moveItem(at: notesDirectory, to: target)
                notesBackup = target
            }
        } catch {
            if movedIndex, let backup { try? FileManager.default.moveItem(at: backup, to: url) }
            throw StateError.recoveryFailed
        }
        requiresRecovery = false
        hasLoaded = true
        noteFiles.replace(with: [:])
        baselines = [:]
        baselineNotes = [:]
        locations = [:]
        retainedNotes = [:]
        unacknowledgedAdoptions = [:]
        deletionBaselines = [:]
        staleSources = [:]
        migrationSource = nil
        migrationIDs = []
        migrationBackup = nil
        schema1Source = nil
        schema1Backup = nil
        lastState = AppState()
        expectsNotesDirectory = false
        notesDirectoryIdentity = nil
        notesDirectoryWentMissing = false
        return StateRecovery(backup: backup, notesBackup: notesBackup, otherNotes: restoredNotesFolders())
    }

    /// Opens what the index and the notes folder still hold, or nil when they can't be opened. Throws, changing
    /// nothing, when what it can read can't be backed up.
    private func recoverReadableIndex() throws -> StateRecovery? {
        guard let data = try? LiveNoteIO.read(url, maximumBytes: LiveNoteIO.maximumIndexBytes),
            (try? readIndex(data)) != nil
        else { return nil }
        let suffix = "backup-\(UUID().uuidString)"
        let backup = url.appendingPathExtension(suffix)
        let notesBackup: URL?
        do {
            try LiveNoteIO.write(data, to: backup, replace: false)
            notesBackup = try setAsideUnreadableFiles(suffix)
        } catch {
            try? LiveNoteIO.remove(backup)
            throw StateError.recoveryFailed
        }
        requiresRecovery = false
        guard let state = try? loadState(withoutMissingNotes: true) else {
            requiresRecovery = true
            return nil
        }
        return StateRecovery(backup: backup, notesBackup: notesBackup, state: state)
    }

    /// The folders beside the index that restores made, newest first.
    private func restoredNotesFolders() -> [URL] {
        func made(_ folder: URL) -> Date {
            (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        }
        let beside = try? FileManager.default.contentsOfDirectory(
            at: url.deletingLastPathComponent(), includingPropertiesForKeys: [.creationDateKey])
        return (beside ?? []).filter { $0.lastPathComponent != "notes" && Self.validDirectoryName($0.lastPathComponent) }
            .sorted { made($0) > made($1) }
    }

    /// Moves note files that can't be read, or a folder that can't be listed, beside the notes folder. Returns where.
    /// When one can't be moved, the others go back.
    private func setAsideUnreadableFiles(_ suffix: String) throws -> URL? {
        guard try LiveNoteIO.exists(notesDirectory) else { return nil }
        let aside = notesDirectory.appendingPathExtension(suffix)
        guard let files = try? LiveNoteIO.files(in: notesDirectory) else {
            try FileManager.default.moveItem(at: notesDirectory, to: aside)
            return aside
        }
        let unreadable = files.values.filter { (try? LiveNoteIO.readNote($0)) == nil }
        guard !unreadable.isEmpty else { return nil }
        try LiveNoteIO.ensureDirectory(aside)
        var moved: [(from: URL, to: URL)] = []
        do {
            for file in unreadable {
                let target = aside.appendingPathComponent(file.lastPathComponent)
                try FileManager.default.moveItem(at: file, to: target)
                moved.append((file, target))
            }
        } catch {
            for move in moved { try? FileManager.default.moveItem(at: move.to, to: move.from) }
            _ = aside.path.withCString { Darwin.rmdir($0) }
            throw error
        }
        return aside
    }
}
