import AppKit
import Foundation
import Observation
import StowCore
import SwiftUI
import UniformTypeIdentifiers

/// Moves notes and backups in and out for Settings, and says what came of the last move.
@MainActor @Observable
final class DataTransfer {
    enum Action: String { case notesFolder, importMarkdown, exportMarkdown, saveBackup, restoreBackup }

    /// The action `status` and `error` are about.
    private(set) var lastAction: Action?
    private(set) var status: String? { didSet { if let status { Announcement.post(status) } } }
    private(set) var error: String? { didSet { if let error { Announcement.post(error) } } }
    private(set) var isRestoring = false
    @ObservationIgnored fileprivate let store: AppStore

    init(store: AppStore) { self.store = store }

    func run(_ action: Action) {
        lastAction = action
        error = nil
        status = nil
        switch action {
        case .notesFolder: DataTransferActions.showNotesFolder(store: store)
        case .importMarkdown: importMarkdown()
        case .exportMarkdown: exportMarkdown()
        case .saveBackup: saveBackup()
        case .restoreBackup: restoreBackup()
        }
    }

    private func importMarkdown() {
        let panel = NSOpenPanel()
        panel.title = "Import Markdown notes"
        panel.allowedContentTypes = [DataTransferActions.markdownType, .plainText]
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        do {
            let urls = panel.urls
            guard urls.allSatisfy({ ["md", "markdown"].contains($0.pathExtension.lowercased()) }) else {
                error = "Choose .md or .markdown files. No notes were imported."
                return
            }
            let sources = try urls.map { url in
                try MarkdownTransfer.decodeNote(
                    DataTransferFiles.read(url, maximumBytes: MarkdownTransfer.maximumNoteByteCount))
            }
            guard !sources.isEmpty else { return }
            store.importMarkdown(sources)
            status = "Imported \(Self.counted(sources.count, "note"))."
        } catch {
            self.error = "No notes were imported. Each file must be readable UTF-8 Markdown, up to 8 MiB."
        }
    }

    private func exportMarkdown() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder for exported notes"
        panel.prompt = "Export notes"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        Task { @MainActor in
            do {
                let snapshot = try await store.portableSnapshot()
                let files = MarkdownTransfer.files(for: snapshot.notes)
                let folder = try DataTransferFiles.exportMarkdown(files, into: parent)
                let secure = snapshot.notes.count - files.count
                let leftOut = secure == 0 ? "" : " \(Self.counted(secure, "secure note")) left out."
                status =
                    "Exported \(Self.counted(files.count, "note")) to \(folder.lastPathComponent).\(leftOut)\(unsavedNotice)"
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            } catch DataTransferFileError.cannotSynchronize {
                error = DataTransferActions.recoverFirst(store)
            } catch {
                self.error = "The notes could not be exported. Check the selected folder and available disk space."
            }
        }
    }

    private func saveBackup() {
        let panel = NSSavePanel()
        panel.title = "Save private Stow backup"
        panel.allowedContentTypes = [DataTransferActions.backupType]
        panel.allowsOtherFileTypes = true
        panel.nameFieldStringValue = "Stow-\(DataTransferFiles.dateStamp()).stowbackup"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            do {
                let snapshot = try await store.portableSnapshot()
                let data = try StowBackup.encode(snapshot, createdAt: .now)
                try DataTransferFiles.writePrivateAtomically(data, to: url)
                let secure = snapshot.notes.count { $0.secure != nil }
                let titles = " It has only the \(secure == 1 ? "title" : "titles") of \(Self.counted(secure, "secure note"))."
                status = "Saved backup to \(url.lastPathComponent).\(secure > 0 ? titles : "")\(unsavedNotice)"
            } catch DataTransferFileError.cannotSynchronize {
                error = DataTransferActions.recoverFirst(store)
            } catch {
                let reason = (error as? PortabilityError)?.localizedDescription
                self.error =
                    "The backup could not be saved. \(reason ?? "Check the selected folder and available disk space.")"
            }
        }
    }

    /// What a copy made while saving fails can't have.
    private var unsavedNotice: String { store.saveError == nil ? "" : " \(DataTransferActions.missesOutsideEdits)" }

    private static func counted(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }

    private func restoreBackup() {
        guard !store.needsNewerStow else { return error = DataTransferActions.recoverFirst(store) }
        let panel = NSOpenPanel()
        panel.title = "Choose a Stow backup to restore"
        panel.allowedContentTypes = [DataTransferActions.backupType, .json]
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let restored: AppState
        do {
            restored = try StowBackup.decode(DataTransferFiles.read(url, maximumBytes: StowBackup.maximumByteCount))
        } catch {
            self.error =
                "The backup could not be opened. Choose a valid Stow backup up to 64 MiB. Your current data has been kept."
            return
        }
        let choice = StowAlert.run(
            "Replace current notes and settings?",
            "“\(url.lastPathComponent)” contains \(Self.counted(restored.notes.count, "note")) and \(Self.counted(restored.pullRequests.count, "cached pull request")). Restoring replaces current notes and settings. GitHub stays as it is here, privacy settings you’ve turned on stay on, and accessories come back turned off. Your current data and old notes folder are kept as backups. Reopen the new notes folder in external editors afterward; the old folder will no longer be watched.",
            buttons: ["Cancel", "Replace and restore"], escape: 0)
        guard choice == 1 else { return }
        isRestoring = true
        Task { @MainActor in
            let success = await store.restoreBackup(restored)
            isRestoring = false
            if success {
                status = "Restored \(Self.counted(restored.notes.count, "note")) from \(url.lastPathComponent)."
            } else {
                error = store.saveError ?? "The backup could not be restored. Check the storage folder and try again."
            }
        }
    }
}

extension SettingsEntry {
    /// A setting whose button moves notes or a backup, with what came of it underneath.
    static func transfer(
        _ action: DataTransfer.Action, _ title: String, button: String, in transfer: DataTransfer, hint: String,
        keywords: String
    ) -> SettingsEntry {
        .control("data.\(action.rawValue)", title, hint: hint, keywords: "\(button) \(keywords)") {
            if action == .restoreBackup, transfer.isRestoring {
                ProgressView().controlSize(.small).accessibilityLabel("Restoring backup")
            }
            Button(button) { transfer.run(action) }.accessibilityIdentifier("data.\(action.rawValue)")
                .disabled(transfer.isRestoring || (action == .exportMarkdown && transfer.store.notes.isEmpty))
        } detail: {
            if transfer.lastAction == action {
                if let status = transfer.status {
                    SettingsMessage(text: status).accessibilityIdentifier("data.status")
                }
                if let error = transfer.error {
                    SettingsMessage(text: error, color: .stowRed).accessibilityIdentifier("data.error")
                }
            }
        }
    }
}

@MainActor
enum DataTransferActions {
    static var markdownType: UTType { UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText }
    static var backupType: UTType { UTType(filenameExtension: "stowbackup", conformingTo: .json) ?? .json }

    static let missesOutsideEdits = "Saving is failing, so edits made in other apps aren’t in it."

    /// Why a profile whose saved data didn't open can't be copied.
    static func recoverFirst(_ store: AppStore) -> String {
        store.needsNewerStow
            ? "Update Stow to open this profile first. Your notes in memory have been kept."
            : "Recover the saved data first. Your notes in memory have been kept."
    }

    static func exportNote(_ note: Note, store: AppStore) {
        guard let file = MarkdownTransfer.files(for: [note]).first else { return }
        let panel = NSSavePanel()
        panel.title = "Export Markdown note"
        panel.allowedContentTypes = [markdownType]
        panel.allowsOtherFileTypes = true
        panel.nameFieldStringValue = file.filename
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { @MainActor in
            do {
                let snapshot = try await store.portableSnapshot()
                guard let current = snapshot.notes.first(where: { $0.id == note.id }) else {
                    showError("The note was removed before export. No file was written.")
                    return
                }
                try DataTransferFiles.writePrivateAtomically(Data(current.markdown.utf8), to: url)
                if store.saveError != nil {
                    StowAlert.run("Exported “\(url.lastPathComponent)”", missesOutsideEdits, buttons: ["OK"])
                }
            } catch DataTransferFileError.cannotSynchronize {
                showError(recoverFirst(store))
            } catch {
                showError("The note could not be exported. Check the selected folder and available disk space.")
            }
        }
    }

    static func showNotesFolder(store: AppStore) {
        if !store.notesDirectory.isRealFolder || !NSWorkspace.shared.open(store.notesDirectory) {
            showError("The notes folder could not be opened. Check the storage folder and try again.")
        }
    }

    static func showNoteFile(_ note: Note, store: AppStore) {
        Task { @MainActor in
            guard await store.flush() else {
                showError("The note could not be saved before opening its file. Keep Stow open and try again.")
                return
            }
            let url = store.notesDirectory.appendingPathComponent("\(note.id.uuidString).md")
            guard FileManager.default.fileExists(atPath: url.path) else {
                showError("The note file could not be found. Open the notes folder to inspect its files.")
                return
            }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private static func showError(_ message: String) {
        StowAlert.run("Stow couldn’t do that", message, buttons: ["OK"])
    }
}

enum DataTransferFileError: Error, Equatable {
    case tooLarge, invalidFilename, cannotCreateFolder, cannotWrite, cannotSynchronize
}

/// Private-on-creation output and bounded reads shared by user-initiated transfer actions.
enum DataTransferFiles {
    static func dateStamp() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: .now)
    }

    static func read(_ url: URL, maximumBytes: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        do { return try PrivateFile.read(handle, maximumBytes: maximumBytes) } catch PrivateFileError.tooLarge {
            throw DataTransferFileError.tooLarge
        }
    }

    static func exportMarkdown(_ files: [MarkdownFile], into parent: URL) throws -> URL {
        let directory = try newExportDirectory(in: parent)
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: directory) } }
        for file in files {
            guard !file.filename.isEmpty, ![".", ".."].contains(file.filename),
                !file.filename.contains("/"), !file.filename.contains("\0")
            else {
                throw DataTransferFileError.invalidFilename
            }
            try writeNewPrivateFile(Data(file.source.utf8), to: directory.appendingPathComponent(file.filename))
        }
        completed = true
        return directory
    }

    static func writePrivateAtomically(_ data: Data, to destination: URL) throws {
        do {
            try PrivateFile.writeAtomically(data, to: destination, temporaryPrefix: ".stow-transfer-")
        } catch is PrivateFileError { throw DataTransferFileError.cannotWrite }
    }

    private static func newExportDirectory(in parent: URL) throws -> URL {
        for _ in 0..<5 {
            let directory = parent.appendingPathComponent(
                "Stow-notes-\(dateStamp())-\(UUID().uuidString)", isDirectory: true)
            do {
                try PrivateFile.createFolder(directory)
                return directory
            } catch PrivateFileError.exists {
                continue
            } catch { throw DataTransferFileError.cannotCreateFolder }
        }
        throw DataTransferFileError.cannotCreateFolder
    }

    private static func writeNewPrivateFile(_ data: Data, to url: URL) throws {
        do {
            try PrivateFile.create(data, at: url)
        } catch is PrivateFileError { throw DataTransferFileError.cannotWrite }
    }
}
