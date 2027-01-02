import AppKit
import StowCore
import SwiftUI

struct NoteView: View {
    @Bindable var store: AppStore
    /// The note this view shows; its body reads no other note and nothing from `store.base`.
    let note: NoteModel
    @Environment(\.stowTheme) private var theme
    @Environment(\.windowChrome) private var chrome
    var detached = false
    /// A detached note's profile. Its color shows as a thin accent and its name in the title area once profile
    /// names show.
    var profile: ProfileHandle?
    /// How tall a board note's editor may grow while it is edited.
    var editorHeightLimit: CGFloat = 176
    /// Board notes can fold back into a one-line row.
    var onCollapse: (() -> Void)?
    /// A board note shows a few lines, and its whole text only while it is being edited.
    @State private var isEditing = false
    @StowMotion private var motion
    /// Only a detached note's header shares its window's title bar row.
    private var headerChrome: WindowChrome { detached ? chrome : WindowChrome() }
    private var noteTheme: StowTheme { theme.onNote(note.color, detached: detached) }

    var body: some View {
        // A note the store has dropped shows nothing.
        if !note.isRemoved { content }
    }

    @ViewBuilder private var content: some View {
        let identity = detached ? profile.flatMap { $0.showsIdentity ? $0.entry : nil } : nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let onCollapse {
                    Button(action: onCollapse) {
                        Image(systemName: "chevron.down").font(theme.font(size: 8, weight: .semibold))
                            .frame(width: 18, height: 22).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.stowMuted)
                        .accessibilityLabel("Collapse note").help("Collapse note")
                }
                if let identity {
                    // The profile's color marks the icon, as on the board's header.
                    Label {
                        Text(verbatim: identity.name).foregroundStyle(.stowMuted)
                    } icon: {
                        Image(systemName: "doc.text").foregroundStyle(Color(stowHex: identity.color))
                    }
                    .font(theme.font(size: 10, weight: .medium)).lineLimit(1)
                }
                Spacer(minLength: 0)
                NoteColorMenu(store: store, note: note, detached: detached)
                // A secure note has no Markdown worth exporting.
                if note.secure == nil {
                    headerButton("square.and.arrow.up", "Export Markdown…", "note.export") {
                        DataTransferActions.exportNote(note.value, store: store)
                    }
                }
                headerButton("trash", "Delete note…", "note.delete") {
                    NoteCommands(store: store, note: note, detached: detached).confirmDelete()
                }
                if detached {
                    headerButton(
                        note.isAlwaysOnTop ? "pin.fill" : "pin", "Always on top", "note.alwaysOnTop", scale: .small
                    ) {
                        store.toggleAlwaysOnTop(note.id)
                    }.accessibilityValue(note.isAlwaysOnTop ? "On" : "Off")
                } else {
                    headerButton("arrow.up.right.square", "Detach note", "note.detach") { store.detachNote(note.id) }
                }
                NoteActionsMenu(store: store, note: note, detached: detached)
            }
            .windowHeaderRow(headerChrome, horizontal: 10, vertical: 0)
            .padding(.top, headerChrome.isInline ? 0 : 6)
            // On the board, a click anywhere else in the header folds the note too.
            .background {
                if let onCollapse { Color.clear.contentShape(Rectangle()).onTapGesture(perform: onCollapse) }
            }

            if detached { SaveFailure(store: store, isCompact: true) }

            if let reference = note.pullRequest {
                Button {
                    AppStore.openLink(reference.url)
                } label: {
                    Label(reference.displayName, systemImage: "link").font(theme.font(size: 10)).lineLimit(1)
                }.buttonStyle(.plain).foregroundStyle(.stowMuted)
                    .padding(.horizontal, 12).padding(.top, 3)
                    .contextMenu {
                        Button("Open pull request") { AppStore.openLink(reference.url) }
                        Button("Remove pull request link") { store.unlinkPullRequest(note.id) }
                    }
                    .accessibilityAction(named: "Remove pull request link") { store.unlinkPullRequest(note.id) }
            } else if case .web(let web) = note.link {
                Button {
                    AppStore.openLink(web.url)
                } label: {
                    Label(web.displayName, systemImage: "link").font(theme.font(size: 10)).lineLimit(1)
                        .truncationMode(.middle)
                }.buttonStyle(.plain).foregroundStyle(.stowMuted)
                    .padding(.horizontal, 12).padding(.top, 3)
                    .help(web.url.absoluteString)
                    .contextMenu {
                        Button("Open link") { AppStore.openLink(web.url) }
                        Button("Remove link") { store.setLink(note.id, to: nil) }
                    }
                    .accessibilityAction(named: "Remove link") { store.setLink(note.id, to: nil) }
                    .accessibilityIdentifier("note.webLink")
            }

            if note.secure != nil {
                // Shown text can be longer than a note's own window.
                if detached {
                    ScrollView { SecureNoteBody(store: store, note: note) }.frame(maxHeight: .infinity)
                } else {
                    SecureNoteBody(store: store, note: note)
                }
            } else {
                editor
            }
            AccessoryViews(store: store, noteID: note.id)
        }
        // Detached notes take the board's background.
        .background(
            theme.noteBackground(note.color, detached: detached), in: RoundedRectangle(cornerRadius: detached ? 0 : 9)
        )
        .overlay { if !detached { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.035)) } }
        .environment(\.stowTheme, noteTheme)
        .preferredColorScheme(theme.colorScheme)
        .disabled(store.isRestoringBackup)
        .accessibilityElement(children: .contain).accessibilityLabel(store.shownTitle(note))
        .background {
            if detached { WindowTitle(title: store.windowTitle(of: note, profileName: identity?.name)) }
        }
    }

    @ViewBuilder private var editor: some View {
        // This view redraws when the note's text changes, external edits included.
        let _ = note.markdown
        // Board notes grow to their whole text while edited; detached notes fill their window.
        NativeEditor(
            text: Binding(
                get: { note.markdown },
                set: { store.edit(note, markdown: $0) }), shouldFocus: store.focusNoteID == note.id,
            focusRequestID: store.focusRequestID, noteID: note.id,
            accessibilityLabel: "\(store.shownTitle(note)), note text", appearance: noteTheme.settings,
            showsChecklists: store.showsChecklists,
            fitsText: detached ? nil : 104...(isEditing ? max(176, editorHeightLimit) : 176),
            onEditingChange: { editing in
                // Growing to the whole text and folding back animate; growth while typing doesn't.
                withAnimation(motion) { isEditing = editing }
                if editing { store.focusTaken(by: note.id) }
            }
        )
        .frame(minHeight: detached ? 120 : nil, maxHeight: detached ? .infinity : nil)
        .overlay(alignment: .topLeading) {
            // An empty note says so, instead of showing a blank card.
            if note.markdown.isEmpty {
                Text("Empty note").font(.system(size: CGFloat(theme.settings.editorFontSize)))
                    .foregroundStyle(.stowMuted).padding(.leading, 9).padding(.top, 8)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8)
    }

    /// Board notes use the card icon size; a detached note's header matches the board's window header.
    @ViewBuilder private func headerButton(
        _ symbol: String, _ label: String, _ identifier: String, scale: Image.Scale = .medium,
        action: @escaping () -> Void
    ) -> some View {
        if detached {
            QuietIconButton(symbol: symbol, label: label, scale: scale, action: action)
        } else {
            CardIconButton(symbol: symbol, label: label, identifier: identifier, scale: scale, action: action)
        }
    }
}

/// The ⋯ menu, built as it opens.
private struct NoteActionsMenu: View {
    let store: AppStore
    let note: NoteModel
    let detached: Bool
    @Environment(\.stowTheme) private var theme

    var body: some View {
        PullDownMenu(
            symbol: "ellipsis", provider: { NoteCommands(store: store, note: note, detached: detached).more },
            label: "Note actions",
            identifier: "note.actions", tint: theme.color(.muted), symbolSize: detached ? 13 : 9,
            symbolWeight: detached ? .regular : .medium
        ).fixedSize()
    }
}

/// The color button: a row of swatches, built as it opens.
private struct NoteColorMenu: View {
    let store: AppStore
    let note: NoteModel
    let detached: Bool
    @Environment(\.stowTheme) private var theme

    var body: some View {
        PullDownMenu(
            symbol: "paintpalette",
            provider: { [[NoteCommands(store: store, note: note, detached: detached).colors]] }, label: "Note color",
            identifier: "note.color",
            value: note.color?.title ?? "None", tint: theme.color(.muted), symbolSize: detached ? 13 : 9,
            symbolWeight: detached ? .regular : .medium
        ).fixedSize()
    }
}

/// A folded note's title, after a lock when the note is secure.
struct NoteRowTitle: View {
    let note: NoteModel
    /// Settings → Notes → Hide note previews.
    var hidesPreview = false
    @Environment(\.stowTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            if note.secure != nil {
                Image(systemName: "lock.fill").font(theme.font(size: 9)).foregroundStyle(.stowMuted)
                    .accessibilityHidden(true)
            }
            Text(verbatim: note.boardTitle).font(theme.font(size: 12, weight: .medium)).lineLimit(1)
                .accessibilityLabel(hidesPreview ? "Note, preview hidden" : note.rowLabel)
        }
    }
}

extension NoteModel {
    /// What VoiceOver reads for a folded note's title.
    var rowLabel: String { secure == nil ? boardTitle : "\(boardTitle), secure note" }
}

/// Blurs what a note row says while previews are hidden, until the pointer rests on it.
struct HiddenPreview: ViewModifier {
    let isHidden: Bool
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content.blur(radius: isHidden && !isHovering ? 5 : 0).onHover { isHovering = $0 }
    }
}

/// Add link…: asks for a web address or a pull request link, and says why an address can't be used.
enum AddLinkPrompt {
    /// Asks until the person enters a usable address or cancels. Returns nil when cancelled.
    @MainActor static func run(appearance: NSAppearance?) -> NoteLink? {
        var address = ""
        var problem: String?
        while true {
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            field.stringValue = address
            field.placeholderString = "https://"
            field.setAccessibilityLabel("Web address")
            field.setAccessibilityIdentifier("note.addLink.address")
            let choice = StowAlert.run(
                "Add link", problem ?? "Enter a web page or pull request address for this note.",
                buttons: ["Add", "Cancel"], accessory: field, appearance: appearance)
            guard choice == 0 else { return nil }
            address = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let link = NoteLink(address: address) { return link }
            problem = "Enter an address that starts with https:// or http://, without a user name or password."
        }
    }
}

struct DetachedNoteLauncher: View {
    let note: NoteModel
    let clock: MinuteClock
    /// Settings → Notes → Hide note previews.
    var hidesPreview = false
    @Environment(\.stowTheme) private var theme
    var action: () -> Void
    var body: some View {
        // Laid out like a folded note's row, with Open in place of the detach button.
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.right.square").font(theme.font(size: 9, weight: .medium))
                    .foregroundStyle(.stowMuted).frame(width: 9).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    NoteRowTitle(note: note, hidesPreview: hidesPreview)
                    HStack(spacing: 6) {
                        if note.secure != nil { Text("Text hidden") }
                        if let link = note.link {
                            Text(verbatim: link.label).accessibilityHidden(hidesPreview)
                        }
                        MinuteAge(clock: clock) { now in Text("Edited \(note.updatedAt.shortAge(relativeTo: now))") }
                    }.font(theme.font(size: 10)).foregroundStyle(.stowMuted).lineLimit(1)
                }.modifier(HiddenPreview(isHidden: hidesPreview))
                Spacer(minLength: 0)
                Text("Open").font(theme.font(size: 10)).foregroundStyle(.stowMuted).accessibilityHidden(true)
            }
            .environment(\.stowTheme, theme.onNote(note.color))
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(theme.noteBackground(note.color), in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.035)) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue("In its own window").accessibilityHint("Shows the note's window")
    }
}

/// The Notes area's typing spot: clicking it starts a note with the cursor ready.
struct NoteComposerRow: View {
    /// With no notes yet, the row also explains what the area is for.
    let isEmpty: Bool
    /// GitHub is on, so a pasted pull request link becomes a card.
    let linksPullRequests: Bool
    /// Set while secure notes are on: a lock beside the row makes one.
    var startSecure: (() -> Void)?
    var start: () -> Void
    @Environment(\.stowTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            row
            if let startSecure {
                CardIconButton(
                    symbol: "lock", label: "New secure note: its text stays hidden until you click it",
                    identifier: "notes.newSecure", action: startSecure)
            }
        }
    }

    private var row: some View {
        Button(action: start) {
            VStack(alignment: .leading, spacing: 4) {
                if isEmpty {
                    Text("A little room to think.").font(theme.font(size: 13, weight: .medium))
                        .foregroundStyle(.stowText)
                }
                Text(Self.prompt(isEmpty: isEmpty, linksPullRequests: linksPullRequests))
                    .font(theme.font(size: isEmpty ? 11 : 12)).foregroundStyle(.stowMuted)
            }
            .padding(isEmpty ? 14 : 12).frame(maxWidth: .infinity, alignment: .leading)
            .background(.stowSurface, in: RoundedRectangle(cornerRadius: isEmpty ? 9 : 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Start a note")
        .accessibilityHint("Starts a note you can type into right away")
        .accessibilityIdentifier("notes.composer")
    }

    static func prompt(isEmpty: Bool, linksPullRequests: Bool) -> String {
        guard isEmpty else { return "Start typing a note…" }
        return linksPullRequests
            ? "Click here and start typing, or paste a pull request link." : "Click here and start typing."
    }
}

/// A board note folded into one line: open it inline, or pop it out into its own window.
struct CollapsedNoteRow: View {
    @Bindable var store: AppStore
    let note: NoteModel
    @Environment(\.stowTheme) private var theme
    @StowMotion private var motion

    var body: some View {
        // Ticked and total task-list items, while checklists are on.
        let progress = store.showsChecklists ? Checklist.progress(in: note.markdown) : nil
        let hidesPreview = store.hidesNotePreviews
        HStack(spacing: 8) {
            Button {
                withAnimation(motion) { store.toggleNoteExpanded(note.id) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(theme.font(size: 8, weight: .semibold)).frame(width: 9)
                        .foregroundStyle(.stowMuted).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        NoteRowTitle(note: note, hidesPreview: hidesPreview)
                        HStack(spacing: 6) {
                            if note.secure != nil { Text("Text hidden") }
                            if let progress {
                                Text("\(progress.done) of \(progress.total)")
                                    .accessibilityLabel("\(progress.done) of \(progress.total) done")
                                    .accessibilityHidden(hidesPreview)
                            }
                            if let link = note.link {
                                Text(verbatim: link.label).accessibilityHidden(hidesPreview)
                            }
                            MinuteAge(clock: store.clock) { now in
                                Text("Edited \(note.updatedAt.shortAge(relativeTo: now))")
                            }
                        }.font(theme.font(size: 10)).foregroundStyle(.stowMuted).lineLimit(1)
                    }.modifier(HiddenPreview(isHidden: hidesPreview))
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(note.color.map { "Collapsed, \($0.title)" } ?? "Collapsed")
            .accessibilityHint("Opens the note")
            CardIconButton(symbol: "arrow.up.right.square", label: "Detach note", identifier: "note.detach") {
                store.detachNote(note.id)
            }
        }
        .environment(\.stowTheme, theme.onNote(note.color))
        .accessibilityElement(children: .contain).accessibilityLabel(store.shownTitle(note))
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(theme.noteBackground(note.color), in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.035)) }
    }
}

/// Names the hosting window, for the Window menu, Mission Control, and VoiceOver.
private struct WindowTitle: NSViewRepresentable {
    let title: String
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        let title = title
        // The view joins its window after its first update.
        DispatchQueue.main.async {
            if let window = view.window, window.title != title { window.title = title }
        }
    }
}
