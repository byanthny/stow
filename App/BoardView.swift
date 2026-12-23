import AppKit
import StowCore
import StowExtensionSDK
import SwiftUI
import UniformTypeIdentifiers

struct BoardView: View {
    @Bindable var store: AppStore
    let profile: ProfileHandle
    var showSettings: () -> Void
    @Environment(\.stowTheme) private var theme
    @Environment(\.windowChrome) private var chrome
    @StowMotion private var motion
    /// Sections showing every card this session; the configured count applies again after relaunch.
    @State private var expandedSections: Set<String> = []
    /// The height of the board's scrolling area. The note being edited grows up to about this tall.
    @State private var visibleHeight: CGFloat = 0
    /// The note being dragged to a new place in Notes.
    @State private var draggedNoteID: UUID?
    /// Tells one drag from the next, so an earlier drag ending clears nothing.
    @State private var dragToken: UUID?

    var body: some View {
        let header = BoardHeader(profile: profile, layout: store.base.boardLayout)
        let iconStyle = header.tint.map { AnyShapeStyle(Color(stowHex: $0)) } ?? AnyShapeStyle(.stowMuted)
        // Reads what the lists below show, never a note's text.
        let notes = store.boardNotes
        let focusRequestID = store.focusRequestID
        let _ = (store.expandedNoteIDs, store.draftNoteID, store.expandedPRs, store.loadingDetails)
        let _ = store.notes.map { ($0.isDetached, $0.link) }
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                // The icon is decorative; the profile menu button over it carries the profile's name.
                ProfileIconView(icon: header.icon, placeholder: "tray").font(theme.font(size: 16, weight: .medium))
                    .foregroundStyle(iconStyle).accessibilityHidden(true)
                    .overlay {
                        // Other profiles to switch to, Hide, Close, New profile…, and Profile settings…, built on open.
                        PullDownMenu(
                            provider: { profile.manager?.profileMenu(for: profile.id) ?? [] }, label: header.name,
                            identifier: "board.profileMenu", toolTip: "Profiles",
                            help: "Switches profiles and opens profile settings", covers: true
                        ).frame(minWidth: 22, minHeight: 22)
                    }
                if let title = header.title {
                    // VoiceOver reads the name from the profile menu button.
                    Text(verbatim: title).font(theme.font(size: 14, weight: .semibold)).lineLimit(1)
                        .accessibilityHidden(true)
                }
                Spacer()
                if store.showsOwnerControl { OwnerControl(store: store) }
                if store.isRefreshing {
                    ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 20)
                        .accessibilityLabel("Refreshing GitHub")
                } else {
                    QuietIconButton(symbol: "arrow.clockwise", label: "Refresh GitHub") {
                        Task { await store.refresh() }
                    }
                }
                QuietIconButton(
                    symbol: store.base.boardAlwaysOnTop ? "pin.fill" : "pin",
                    label: store.base.boardAlwaysOnTop ? "Unpin board from top" : "Pin board on top", scale: .small
                ) { store.toggleBoardAlwaysOnTop() }
                .accessibilityValue(store.base.boardAlwaysOnTop ? "Pinned" : "Unpinned")
                .accessibilityIdentifier("board.alwaysOnTop")
                QuietIconButton(symbol: "plus", label: "New note") { store.addNote() }
                QuietIconButton(symbol: "slider.horizontal.3", label: "Settings") { showSettings() }
            }
            .windowHeaderRow(chrome, horizontal: 15, vertical: 8)
            Divider().overlay(.white.opacity(0.025))
            ScrollViewReader { proxy in
                ScrollView {
                    // Section headers stay pinned so a long list still shows which section it is in.
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        banners.padding(.horizontal, 14).padding(.top, 14)
                        ForEach(store.base.boardLayout.order, id: \.self) { section in
                            boardSection(section, notes: notes)
                        }
                        ForEach(store.moduleSections) { moduleSection($0) }
                        if store.base.githubEnabled, let message = store.githubMessage {
                            Label(message, systemImage: "wifi.exclamationmark")
                                .font(theme.font(size: 10)).foregroundStyle(.stowMuted)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 14).padding(.bottom, 14)
                        }
                        AccessoryViews(store: store)
                    }.accessibilityElement(children: .contain).accessibilityLabel("Board contents").padding(.bottom, 14)
                }
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: { height in
                    visibleHeight = height
                }
                .onChange(of: focusRequestID) { _, _ in
                    guard let id = store.focusNoteID else { return }
                    Task { @MainActor in
                        await Task.yield()
                        withAnimation(motion) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
            HStack(spacing: 5) {
                Spacer()
                if !store.base.githubEnabled {
                    Text("Notes only")
                } else if let refreshed = store.base.lastRefreshAt {
                    MinuteAge(clock: store.clock) { now in Text("Updated \(refreshed.shortAge(relativeTo: now))") }
                } else {
                    Text("Notes are saved on this Mac")
                }
            }.font(theme.font(size: 10)).foregroundStyle(.stowMuted).padding(.horizontal, 15).padding(.top, 6)
                .padding(.bottom, 9)
        }
        .foregroundStyle(.stowText).background(.stowBackground)
        .preferredColorScheme(theme.colorScheme)
        .frame(minWidth: 320, minHeight: 320)
        .disabled(store.isRestoringBackup)
    }

    @ViewBuilder private var banners: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.offersGitHubSetup { githubSetup }
            if let actual = store.accountMismatch { accountMismatchBanner(actual: actual) }
            if let error = store.saveError {
                VStack(alignment: .leading, spacing: 6) {
                    Label(error, systemImage: "exclamationmark.triangle").font(theme.font(size: 11))
                    Button(store.storageNeedsRecovery ? "Recover saved data…" : "Retry saving") {
                        if store.storageNeedsRecovery {
                            confirmRecovery()
                        } else {
                            Task { _ = await store.flush() }
                        }
                    }.buttonStyle(.link).font(theme.font(size: 11))
                }.foregroundStyle(.stowAmber)
            }
            if let message = store.noteFileMessage {
                Label(message, systemImage: "doc.on.doc")
                    .font(theme.font(size: 11)).foregroundStyle(.stowAmber)
            }
            if let release = profile.manager?.updates.notice { updateNotice(release) }
        }
        .animation(motion, value: profile.manager?.updates.notice)
    }

    /// A quiet line offering a newer release, until it is dismissed or this Mac runs that release.
    private func updateNotice(_ release: StowRelease) -> some View {
        let title = "Stow \(release.version) is available"
        let viewLabel = "View the Stow \(release.version) release"
        return HStack(spacing: 6) {
            Label(title, systemImage: "arrow.down.circle").font(theme.font(size: 11)).lineLimit(1)
            Spacer(minLength: 4)
            Button("View") { AppStore.openLink(release.page) }
                .buttonStyle(.link).font(theme.font(size: 11))
                .accessibilityLabel(viewLabel)
            QuietIconButton(symbol: "xmark", label: "Dismiss update notice", scale: .small) {
                profile.manager?.updates.dismissNotice()
            }
        }
        .foregroundStyle(.stowMuted)
        .accessibilityElement(children: .contain).accessibilityIdentifier("updates.notice")
    }

    private func accountMismatchBanner(actual: String) -> some View {
        let message = "GitHub is signed in as \(actual). This profile uses \(store.base.viewerLogin ?? "another account")."
        return VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "person.crop.circle.badge.exclamationmark").font(theme.font(size: 11))
            Button("Use \(actual) here") { Task { await store.useCurrentAccount() } }
                .buttonStyle(.link).font(theme.font(size: 11))
                .accessibilityLabel("Use \(actual) here for this profile")
                .accessibilityIdentifier("github.useCurrentAccount")
        }.foregroundStyle(.stowAmber)
            .accessibilityElement(children: .contain).accessibilityIdentifier("github.accountMismatch")
    }

    @ViewBuilder private func boardSection(_ section: BoardLayout.Section, notes: BoardNotes) -> some View {
        switch section {
        case .needsYou:
            if store.base.githubEnabled { prSection("Needs you", section: .needsYou, notes: notes.underCards) }
        case .waiting:
            if store.base.githubEnabled { prSection("Waiting", section: .waiting, notes: notes.underCards) }
        case .watching: if store.base.githubEnabled { watchingSection(notes: notes.underCards) }
        case .merged: if store.base.githubEnabled { mergedSection(notes: notes.underCards) }
        case .notes: notesSection(placing: notes)
        }
    }

    private var githubSetup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Show your pull requests?").font(theme.font(size: 13, weight: .medium))
            Text(
                "Stow can use your existing GitHub CLI login for github.com. Pull request titles and status are stored on this Mac. Notes work either way."
            )
            .font(theme.font(size: 11)).foregroundStyle(.stowMuted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Use GitHub") { store.answerGitHubSetup(useGitHub: true) }
                    .controlSize(.small).accessibilityIdentifier("github.setup.use")
                Button("Not now") { store.answerGitHubSetup(useGitHub: false) }
                    .controlSize(.small).accessibilityIdentifier("github.setup.dismiss")
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(.stowSurface, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityElement(children: .contain).accessibilityIdentifier("github.setup")
    }

    /// The Notes section listing the notes the board shows there now.
    var notesSection: some View { notesSection(placing: store.boardNotes) }

    private func notesSection(placing placed: BoardNotes) -> some View {
        let heading = NotesHeading(placed)
        let notes = placed.listed
        return pinnedSection(
            "Notes", count: heading.count, detail: heading.detail, id: BoardLayout.Section.notes.rawValue,
            animatesOn: NoteRowsKey(ids: notes.map(\.id), draftID: store.draftNoteID)
        ) {
            if let first = notes.first { NoteSummary(note: first) }
        } content: {
            // Click and start typing; a started note that stays empty goes away again.
            if store.draftNoteID == nil {
                NoteComposerRow(isEmpty: store.notes.isEmpty) { store.startNote() }
            }
            ForEach(notes) { note in
                // Folded and detached notes drag to a new place; an open note moves from its ⋯ menu.
                if note.isDetached || !store.isNoteExpanded(note.id) {
                    noteRow(note)
                        .onDrag {
                            let token = UUID()
                            let (dragged, current) = ($draggedNoteID, $dragToken)
                            dragged.wrappedValue = note.id
                            current.wrappedValue = token
                            // A drag dropped elsewhere or cancelled ends with nothing left dragged.
                            return NoteDrop.provider(for: note.markdown) {
                                if current.wrappedValue == token { dragged.wrappedValue = nil }
                            }
                        }
                        .onDrop(
                            of: [.plainText],
                            delegate: NoteDrop(
                                target: note.id, dragged: $draggedNoteID, store: store, animation: motion))
                } else {
                    noteRow(note)
                }
            }
        }
    }

    /// A note on the board: a launcher for a detached note, the note itself while expanded, or its folded row.
    private func noteRow(_ note: NoteModel) -> some View {
        Group {
            if note.isDetached {
                DetachedNoteLauncher(note: note, clock: store.clock) { store.detachNote(note.id) }
            } else if store.isNoteExpanded(note.id) {
                // Leaves room for the pinned section header and the note's own header.
                NoteView(store: store, note: note, editorHeightLimit: max(176, visibleHeight - 96)) {
                    withAnimation(motion) {
                        store.toggleNoteExpanded(note.id)
                    }
                }
            } else {
                CollapsedNoteRow(store: store, note: note)
            }
        }.id(note.id)
    }

    private func prSection(
        _ title: String, section: AttentionSection, notes: [String: [NoteModel]]
    ) -> some View {
        let cards = store.cards(in: section)
        return cardSection(
            title, cards: cards, id: section.rawValue, notes: notes,
            needsAttention: section == .needsYou && !cards.isEmpty,
            emptyText: section == .needsYou ? "Nothing needs you right now." : "No pull requests waiting.")
    }

    /// Pinned pull requests from others. It hides while there are none.
    @ViewBuilder private func watchingSection(notes: [String: [NoteModel]]) -> some View {
        let cards = store.cards(in: .watching)
        if !cards.isEmpty {
            cardSection("Watching", cards: cards, id: BoardLayout.Section.watching.rawValue, notes: notes)
        }
    }

    /// Unpinned merged and closed cards, collapsed until opened. It hides while there are none.
    @ViewBuilder private func mergedSection(notes: [String: [NoteModel]]) -> some View {
        let cards = store.mergedCards
        if !cards.isEmpty { cardSection("Merged", cards: cards, id: BoardLayout.Section.merged.rawValue, notes: notes) }
    }

    /// A section of cards, each followed by its notes. A card with notes always shows, like a pinned one.
    private func cardSection(
        _ title: String, cards: [PullRequestSnapshot], id: String, notes: [String: [NoteModel]],
        needsAttention: Bool = false, emptyText: String? = nil
    ) -> some View {
        let expanded = expandedSections.contains(id)
        let pins = store.base.pins
        let keeping = Set(notes.keys)
        let layout = store.base.boardLayout
        let listed = SectionCards(cards, layout: layout, pins: pins, keeping: keeping, expanded: expanded)
        let limited = SectionCards(cards, layout: layout, pins: pins, keeping: keeping, expanded: false).moreCount > 0
        let noteCount = cards.reduce(0) { $0 + (notes[$1.id]?.count ?? 0) }
        let noteDetail = noteCount > 0 ? "\(noteCount) \(noteCount == 1 ? "note" : "notes")" : nil
        return pinnedSection(
            title, count: cards.count, detail: noteDetail, id: id, needsAttention: needsAttention
        ) {
            SectionSummary(
                text: cards.prefix(2).map { "\($0.reference.repository): \($0.title)" }.joined(separator: " · "))
        } content: {
            if cards.isEmpty, let emptyText {
                Text(emptyText).font(theme.font(size: 11)).foregroundStyle(.stowMuted).padding(.vertical, 3)
            }
            ForEach(listed.groups) { group in
                if let owner = group.owner {
                    OwnerSubheading(owner: owner, repository: group.repository, count: group.count)
                }
                ForEach(group.cards) { pr in
                    let isExpanded = store.expandedPRs.contains(pr.id)
                    PRCard(
                        store: store, pr: pr, isPinned: pins.contains(pr.reference), isExpanded: isExpanded,
                        isLoading: store.loadingDetails.contains(pr.id), reviewBadge: store.reviewBadge(for: pr))
                    ForEach(notes[pr.id] ?? []) { note in noteRow(note).padding(.leading, 12) }
                }
            }
            if limited {
                Button(expanded ? "Show fewer" : "Show \(listed.moreCount) more") {
                    withAnimation(motion) {
                        if expanded { expandedSections.remove(id) } else { expandedSections.insert(id) }
                    }
                }
                .buttonStyle(.plain).font(theme.font(size: 10, weight: .medium)).foregroundStyle(.stowMuted)
                .padding(.leading, 2)
            }
        }
    }

    /// A module's section of plain cards, after the board's own sections.
    private func moduleSection(_ section: ModuleSectionCards) -> some View {
        pinnedSection(section.spec.title, count: section.cards.count, id: section.id) {
            SectionSummary(text: section.cards.prefix(2).compactMap(\.summary).joined(separator: " · "))
        } content: {
            if section.cards.isEmpty, let emptyText = section.spec.emptyText {
                Text(emptyText).font(theme.font(size: 11)).foregroundStyle(.stowMuted).padding(.vertical, 3)
            }
            ForEach(section.cards) { ModuleCardView(card: $0) }
        }
    }

    /// A section with a pinned header. Changes to `animatesOn` animate its rows coming, going and moving.
    private func pinnedSection<Summary: View, Content: View>(
        _ title: String, count: Int, detail: String? = nil, id: String, needsAttention: Bool = false,
        animatesOn: AnyHashable? = nil, @ViewBuilder summary: () -> Summary, @ViewBuilder content: () -> Content
    ) -> some View {
        let isCollapsed = store.sectionIsCollapsed(id)
        return Section {
            VStack(alignment: .leading, spacing: 9) {
                if isCollapsed {
                    summary()
                } else {
                    content()
                }
            }
            .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 18)
            .animation(motion, value: animatesOn)
        } header: {
            BoardSectionHeader(
                title: title, count: count, detail: detail, isCollapsed: isCollapsed, needsAttention: needsAttention
            ) { store.toggleSection(id) }
            .padding(.horizontal, 14).padding(.vertical, 4)
            // A pinned header covers cards scrolling beneath it, even on a translucent board.
            .background { Rectangle().fill(.ultraThinMaterial).overlay(.stowBackground) }
        }
    }

    private func confirmRecovery() {
        let choice = StowAlert.run(
            "Back up saved data and start recovery?",
            "The existing file will be kept beside state.json as a backup. Notes currently in memory will be saved as the new state.",
            buttons: ["Back up and recover", "Cancel"])
        if choice == 0 { Task { await store.recoverState() } }
    }
}

extension BoardLayout.Section {
    var title: String {
        switch self {
        case .needsYou: "Needs you"
        case .notes: "Notes"
        case .waiting: "Waiting"
        case .watching: "Watching"
        case .merged: "Merged"
        }
    }
}

private struct BoardSectionHeader: View {
    let title: String
    let count: Int
    /// Words after the count, such as how many notes an owner filter hides.
    var detail: String?
    let isCollapsed: Bool
    @Environment(\.stowTheme) private var theme
    var needsAttention = false
    var toggle: () -> Void
    @StowMotion private var motion

    var body: some View {
        Button {
            withAnimation(motion) { toggle() }
        } label: {
            row
        }.buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
            .accessibilityAddTraits(.isHeader)
            .help("\(isCollapsed ? "Expand" : "Collapse") \(title)")
    }

    private var label: String { detail.map { "\(title), \(count), \($0)" } ?? "\(title), \(count)" }

    private var row: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right").font(theme.font(size: 8, weight: .semibold))
                .rotationEffect(.degrees(isCollapsed ? 0 : 90)).frame(width: 9)
            Text(title).font(theme.font(size: 11, weight: .semibold))
            Text(verbatim: "\(count)").font(theme.font(size: 10)).foregroundStyle(.stowMuted)
            if let detail { Text(verbatim: "· \(detail)").font(theme.font(size: 10)).foregroundStyle(.stowMuted) }
            if needsAttention && isCollapsed { Circle().fill(.stowAmber).frame(width: 4, height: 4) }
            Spacer()
        }.padding(.vertical, 3).contentShape(Rectangle())
    }
}

/// Moves the note dragged from Notes to the place of the note it's dropped on. Other text dropped there does nothing.
private struct NoteDrop: DropDelegate {
    let target: UUID
    @Binding var dragged: UUID?
    let store: AppStore
    let animation: Animation?

    func validateDrop(info: DropInfo) -> Bool { dragged != nil && dragged != target }

    /// The note's text to drag, calling `ended` once the drag is over and the provider is released.
    static func provider(for text: String, ended: @escaping @MainActor () -> Void) -> NSItemProvider {
        let provider = NSItemProvider(object: text as NSString)
        objc_setAssociatedObject(provider, &endKey, DragEnd(ended), .OBJC_ASSOCIATION_RETAIN)
        return provider
    }

    nonisolated(unsafe) private static var endKey: UInt8 = 0

    /// Calls its action on the main thread when released.
    private final class DragEnd: NSObject, @unchecked Sendable {
        private let action: @MainActor () -> Void
        init(_ action: @escaping @MainActor () -> Void) { self.action = action }
        deinit {
            let action = action
            DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let id = dragged, let provider = info.itemProviders(for: [.plainText]).first else { return false }
        dragged = nil
        let target = target
        let store = store
        let animation = animation
        // A drag that ended elsewhere leaves `dragged` set, so the dropped text must be that note's.
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            let text = (object as? NSString).map(String.init)
            Task { @MainActor in
                guard let text, text == store.note(id)?.markdown else { return }
                withAnimation(animation) { store.moveNote(id, onto: target) }
            }
        }
        return true
    }
}

/// A card from a module other than GitHub, drawn from its plain values.
struct ModuleCardView: View {
    let card: ModuleCard
    @Environment(\.stowTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !card.eyebrow.isEmpty { eyebrow.font(theme.font(size: 11, weight: .medium)).lineLimit(1) }
            Text(verbatim: card.title).font(theme.font(size: 12, weight: .medium)).lineLimit(2)
            if let status = card.status {
                HStack(spacing: 8) {
                    if let headline = status.headline {
                        Text(verbatim: headline).font(theme.font(size: 11)).foregroundStyle(color(status.tone))
                    }
                    ForEach(status.notes, id: \.self) { note in
                        Text(verbatim: note).font(theme.font(size: 10)).foregroundStyle(.stowMuted)
                    }
                }.lineLimit(1)
            }
            if let indicator = card.indicator {
                Text(verbatim: indicator.label).font(theme.font(size: 10)).foregroundStyle(.stowMuted).lineLimit(1)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(.stowSurface, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            switch card.outline {
            case .success: RoundedRectangle(cornerRadius: 9).strokeBorder(.stowGreen)
            case .done: RoundedRectangle(cornerRadius: 9).strokeBorder(.stowPurple)
            case nil: RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.035))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("module.card")
    }

    private var eyebrow: Text {
        let accent = card.accentKey.map {
            Color(stowHex: RepositoryColor.hex(forKey: $0, onSurface: theme.settings.colors.surface))
        }
        return card.eyebrow.reduce(Text(verbatim: "")) { line, run in
            switch run.style {
            case .plain: line + Text(verbatim: run.text).foregroundStyle(.stowText)
            case .accent: line + Text(verbatim: run.text).foregroundStyle(accent ?? theme.color(.text))
            case .muted: line + Text(verbatim: run.text).font(theme.font(size: 10)).foregroundStyle(.stowMuted)
            }
        }
    }

    private func color(_ tone: ModuleTone) -> StowColor {
        switch tone {
        case .success: .stowGreen
        case .failure: .stowRed
        case .pending: .stowAmber
        case .neutral: .stowMuted
        }
    }
}

/// What the Notes rows animate on: notes coming, going and moving, and the composer giving way to a new note.
private struct NoteRowsKey: Hashable {
    var ids: [UUID]
    var draftID: UUID?
}

/// A collapsed section's one-line summary.
private struct SectionSummary: View {
    let text: String
    @Environment(\.stowTheme) private var theme

    var body: some View {
        if !text.isEmpty {
            Text(text).font(theme.font(size: 10)).foregroundStyle(.stowMuted).lineLimit(1).padding(.leading, 15)
        }
    }
}

/// The collapsed Notes section's summary, the first listed note's title, so only this view reads its text.
private struct NoteSummary: View {
    let note: NoteModel
    var body: some View { SectionSummary(text: note.boardTitle) }
}

/// What the Notes header counts: the notes it lists, not those under cards, and how many linked notes an owner
/// filter hides.
struct NotesHeading: Equatable {
    var count: Int
    var hiddenCount: Int
    /// What the header says after the count while notes are hidden.
    var detail: String? { hiddenCount > 0 ? "\(hiddenCount) hidden" : nil }
}

extension NotesHeading {
    @MainActor init(_ placed: BoardNotes) { self.init(count: placed.listed.count, hiddenCount: placed.hiddenCount) }
    @MainActor init(store: AppStore) { self.init(store.boardNotes) }
}

/// An owner's name and card count above its cards while the board groups pull requests by owner.
private struct OwnerSubheading: View {
    let owner: String
    /// Set while the board groups by repository; its name takes the cards' repository color.
    var repository: PullRequestReference?
    let count: Int
    @Environment(\.stowTheme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            title.font(theme.font(size: 10, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Text(verbatim: "\(count)").font(theme.font(size: 10))
            Spacer(minLength: 0)
        }
        .foregroundStyle(.stowMuted).padding(.leading, 2).padding(.top, 2)
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: "\(name), \(count)"))
        .accessibilityAddTraits(.isHeader)
    }

    private var name: String { repository.map { "\($0.owner)/\($0.repository)" } ?? owner }

    private var title: Text {
        guard let repository else { return Text(verbatim: owner) }
        let color = Color(stowHex: RepositoryColor.hex(for: repository, onSurface: theme.settings.colors.surface))
        return Text(verbatim: repository.owner) + Text(verbatim: "/\(repository.repository)").foregroundStyle(color)
    }
}

/// What the board header shows for its profile.
struct BoardHeader: Equatable {
    /// The profile's name, which labels the profile menu button.
    var name: String
    /// The title beside the icon: the profile's name, unless Settings → Board → Show board title is off.
    var title: String?
    /// The profile's icon when this Mac can show it; nil shows the tray.
    var icon: ProfileIcon?
    /// The profile's color for the icon once colors show; nil keeps the muted tray color.
    var tint: String?

    @MainActor
    init(profile: ProfileHandle, layout: BoardLayout) {
        let entry = profile.entry
        name = entry?.name ?? "Stow"
        title = layout.showsTitle ? name : nil
        icon = entry?.icon?.displayable
        tint = profile.showsIdentity ? entry?.color : nil
    }
}
