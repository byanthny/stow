import AppKit
import Observation
import StowCore
import SwiftUI

/// Every setting, in the order Settings lists them. Each page's entries are beside the rows they use.
@MainActor struct SettingsCatalog {
    let store: AppStore
    /// The profile these settings belong to.
    let profile: ProfileHandle
    let state: SettingsState

    var sections: [SettingsSection] { general + profiles + appearance + board + notes + modules + backup }

    /// The settings that can be used now: a module's while it's on.
    var usableSections: [SettingsSection] {
        sections.compactMap { $0.filter { entry in entry.moduleID.map(store.isModuleOn) ?? true } }
    }

    /// The settings a search finds by their words, never by their values, so using one can't make it leave.
    func sections(matching query: SettingsQuery) -> [SettingsSection] {
        sections.compactMap { section in
            section.filter { query.matches([$0.title, $0.hint, $0.keywords, section.page.title, section.title]) }
        }
    }

    /// Only a profile among several can hide or be switched from.
    var hasSeveralProfiles: Bool { (profile.manager?.profiles.count ?? 1) > 1 }

    /// A line under a page's title.
    func note(for page: SettingsPage) -> String? {
        switch page {
        case .general where hasSeveralProfiles: "These settings apply to every profile."
        case .appearance: "Make Stow feel at home. Changes apply to the board and every open note."
        default: nil
        }
    }

    private var layout: BoardLayout { store.base.boardLayout }
}

/// What Settings remembers while its window exists, so that a row a search leaves out loses nothing.
@MainActor @Observable
final class SettingsState {
    static let shortcutID = "desktop.quickNoteShortcut"

    /// The desktop setting changed last, which says why when the change didn't take. The shortcut can also fail as
    /// Stow starts.
    var changedDesktopSetting = shortcutID
    /// Why the last change to profiles failed, and the setting it was for.
    private(set) var profileProblem: (id: String, text: String)?
    /// What came of resetting the profile list.
    var profileListStatus: String?
    /// The modules with a card restored here, whose list stays once it's empty.
    var restoredModules: Set<String> = []
    let theme: ThemeTransfer
    let data: DataTransfer

    init(store: AppStore) {
        theme = ThemeTransfer(store: store)
        data = DataTransfer(store: store)
    }

    /// Nil clears the message.
    func reportProfileProblem(_ problem: String?, in id: String) { profileProblem = problem.map { (id, $0) } }
}

// MARK: Board

extension SettingsCatalog {
    private var board: [SettingsSection] {
        [
            SettingsSection(
                .board,
                [
                    .toggle(
                        "board.showsTitle", "Show board title", keywords: "name header",
                        get: { layout.showsTitle }, set: { store.setShowsBoardTitle($0) }),
                    .control("board.visibleCards", "Cards before Show more", keywords: "pull requests number limit") {
                        VisibleCardsPicker(store: store)
                    },
                    .toggle(
                        "board.showsModulePanels", "Panels behind modules",
                        hint: "Each module’s sections sit on a faint background of its own.",
                        keywords: "module color background icon tell apart",
                        get: { layout.showsModulePanels }, set: { store.setShowsModulePanels($0) }),
                    .toggle(
                        "board.showsModuleIcons", "Module icons",
                        hint: "A small icon beside each section’s name says which module it comes from.",
                        keywords: "module color background icon tell apart",
                        get: { layout.showsModuleIcons }, set: { store.setShowsModuleIcons($0) }),
                ]),
            SettingsSection(
                .board, title: "Section order",
                [
                    SettingsEntry(
                        "board.sectionOrder", "Section order", keywords: "needs you waiting watching merged move"
                    ) {
                        SectionOrderRow(store: store)
                    }
                ]),
            SettingsSection(
                .board, id: "board.reset",
                [
                    .control(
                        "board.reset", "Reset board layout",
                        hint:
                            "Defaults: title shown; Needs you, Notes, Waiting, Watching, Merged; 3 cards per section; no module panels or icons; notes start collapsed; organizations A to Z and not grouped; the organization filter shows only when needed; it never hides notes.",
                        keywords: "restore"
                    ) {
                        Button("Reset") { store.resetBoardLayout() }.disabled(layout == BoardLayout())
                            .accessibilityLabel("Reset board layout")
                    }
                ]),
        ]
    }

    private var notes: [SettingsSection] {
        [
            SettingsSection(
                .notes,
                [
                    .toggle(
                        "board.notesStartCollapsed", "Notes start collapsed", keywords: "fold open",
                        get: { layout.notesStartCollapsed }, set: { store.setNotesStartCollapsed($0) }),
                    .toggle(
                        "board.showsChecklists", "Checklists in notes",
                        hint: "Lines like - [ ] show a box to click. ⇧⌘L makes lines into items; ⇧⌘U ticks them.",
                        keywords: "todo task checkbox",
                        get: { store.showsChecklists }, set: { store.setShowsChecklists($0) }),
                ]),
            SettingsSection(
                .notes, title: "Privacy",
                [
                    .toggle(
                        "board.secureNotes", "Secure notes",
                        hint:
                            "A secure note hides its own text, such as a password, until you click it, and keeps that text in your Keychain instead of its file. Make one with the lock beside the Notes composer or File → New secure note…, or hide a note’s text with Make secure… in its ⋯ menu. Secure notes you already have stay either way.",
                        keywords: "password secret code lock",
                        get: { store.secureNotesEnabled }, set: { store.setSecureNotesEnabled($0) }),
                    .toggle(
                        "board.hidesNotePreviews", "Hide note previews",
                        hint:
                            "Blurs folded notes on the board until the pointer rests on one, and leaves note text out of window titles and the menu bar.",
                        keywords: "blur private screen sharing",
                        get: { store.hidesNotePreviews }, set: { store.setHidesNotePreviews($0) }),
                ]),
            SettingsSection(
                .notes, title: "Files",
                [
                    .transfer(
                        .notesFolder, "Notes folder", button: "Open notes folder", in: state.data,
                        hint: "Notes are live Markdown files. Open the notes folder to edit them in another app.",
                        keywords: "finder"),
                    .transfer(
                        .importMarkdown, "Import notes", button: "Import Markdown…", in: state.data,
                        hint: "Adds a note for each file.", keywords: "add"),
                    .transfer(
                        .exportMarkdown, "Export notes", button: "Export all notes…", in: state.data,
                        hint: "Creates Markdown copies in a new folder, leaving your live files in place.",
                        keywords: "save copy"),
                ]),
        ]
    }
}

private struct VisibleCardsPicker: View {
    let store: AppStore

    var body: some View {
        let shown = store.base.boardLayout.visiblePullRequests
        Picker(
            "Cards before Show more", selection: Binding(get: { shown }, set: { store.setVisiblePullRequests($0) })
        ) {
            ForEach([3, 5, 10], id: \.self) { count in Text(verbatim: "\(count)").tag(count) }
            Text("All").tag(0)
            if ![0, 3, 5, 10].contains(shown) { Text(verbatim: "\(shown)").tag(shown) }
        }.pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityIdentifier("board.visibleCards")
    }
}

/// The board's own sections with buttons to move them, once a module fills some of them.
private struct SectionOrderRow: View {
    let store: AppStore

    var body: some View {
        if store.fillsBoardSections {
            let order = store.base.boardLayout.order
            VStack(spacing: 0) {
                ForEach(Array(order.enumerated()), id: \.element) { index, section in
                    if index > 0 { SettingsHairline() }
                    HStack(spacing: 6) {
                        Text(section.title)
                        Spacer()
                        Button {
                            store.moveBoardSection(section, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }.disabled(index == 0).accessibilityLabel("Move \(section.title) up")
                        Button {
                            store.moveBoardSection(section, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }.disabled(index == order.count - 1).accessibilityLabel("Move \(section.title) down")
                    }.settingsRowInsets()
                }
            }
        } else {
            SettingsMessage(text: "A module’s sections, such as Needs you, join this list when it’s on.")
                .settingsRowInsets()
        }
    }
}

// MARK: Backup

extension SettingsCatalog {
    private var backup: [SettingsSection] {
        [
            SettingsSection(
                .backup,
                [
                    .transfer(
                        .saveBackup, "Save a backup", button: "Save backup…", in: state.data,
                        hint:
                            "Backups include note text, settings, and cached pull requests. Keep them private. GitHub credentials are not included.",
                        keywords: "export copy"),
                    .transfer(
                        .restoreBackup, "Restore a backup", button: "Restore backup…", in: state.data,
                        hint: "Replaces this profile’s notes and settings. Your current data is kept as a backup.",
                        keywords: "import move mac"),
                    .control(
                        "data.folder", "Data folder",
                        hint: "Notes, cached pull requests, and settings are stored on this Mac. No analytics or sync.",
                        keywords: "local finder storage privacy"
                    ) {
                        Button("Show data folder") {
                            NSWorkspace.shared.selectFile(
                                store.stateURL.path,
                                inFileViewerRootedAtPath: store.stateURL.deletingLastPathComponent().path)
                        }
                    },
                ])
        ]
    }
}
