import AppKit
import StowCore
import SwiftUI
import UniformTypeIdentifiers

/// The board, or one module's sections in a window of their own.
struct BoardView: View {
    @Bindable var store: AppStore
    let profile: ProfileHandle
    /// Set in a module's own window.
    var module: String?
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
        let _ = (store.expandedNoteIDs, store.draftNoteID, store.expandedItems, store.loadingDetails)
        let _ = store.notes.map { ($0.isDetached, $0.link) }
        VStack(spacing: 0) {
            if let module {
                ModuleWindowHeader(store: store, profile: profile, moduleID: module)
            } else {
                HStack(spacing: 7) {
                    // The icon is decorative; the profile menu button over it carries the profile's name.
                    ProfileIconView(icon: header.icon, placeholder: "tray").font(theme.font(size: 16, weight: .medium))
                        .foregroundStyle(iconStyle).accessibilityHidden(true)
                        .overlay {
                            // Other profiles to switch to, Hide, Close, New profile…, and Profile settings…, built
                            // on open.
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
                    if store.showsOwnerControl, !store.isInWindow(GitHubModuleID.module) { OwnerControl(store: store) }
                    if !store.enabledModules.isEmpty {
                        if store.isRefreshing {
                            ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 20)
                                .accessibilityLabel("Refreshing board")
                        } else {
                            QuietIconButton(symbol: "arrow.clockwise", label: "Refresh board") {
                                Task { await store.refreshBoard() }
                            }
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
            }
            Divider().overlay(.white.opacity(0.025))
            ScrollViewReader { proxy in
                ScrollView {
                    // Section headers stay pinned so a long list still shows which section it is in.
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        if module == nil { banners.padding(.horizontal, 14).padding(.top, 14) }
                        ForEach(store.boardRows(inWindowOf: module)) { boardRow($0, notes: notes) }
                        ForEach(store.moduleMessages(inWindowOf: module), id: \.self) { message in
                            Label(message, systemImage: "wifi.exclamationmark")
                                .font(theme.font(size: 10)).foregroundStyle(.stowMuted)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 14).padding(.bottom, 14)
                        }
                        if store.needsGitHubCLI, module ?? GitHubModuleID.module == GitHubModuleID.module {
                            GitHubCLIButton().padding(.horizontal, 14).padding(.bottom, 14)
                        }
                        if module == nil { AccessoryViews(store: store) }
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
            // The last line is about GitHub, so another module's window goes without it.
            if module == nil || module == GitHubModuleID.module { footer }
        }
        .foregroundStyle(.stowText).background(.stowBackground)
        .preferredColorScheme(theme.colorScheme)
        .frame(minWidth: module == nil ? 320 : 260, minHeight: module == nil ? 320 : 180)
        .disabled(store.isRestoringBackup)
    }

    private var footer: some View {
        HStack(spacing: 5) {
            Spacer()
            switch BoardFooter(store: store) {
            case .notesOnly: Text("Notes only")
            case .updated(let refreshed):
                MinuteAge(clock: store.clock) { now in Text("Updated \(refreshed.shortAge(relativeTo: now))") }
            case .saved: Text("Notes are saved on this Mac")
            }
        }.font(theme.font(size: 10)).foregroundStyle(.stowMuted).padding(.horizontal, 15).padding(.top, 6)
            .padding(.bottom, 9)
    }

    @ViewBuilder private var banners: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.offersGitHubSetup { githubSetup }
            ForEach(store.accountMismatches) { accountMismatchBanner($0) }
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

    private func accountMismatchBanner(_ mismatch: AccountMismatch) -> some View {
        let actual = mismatch.actual
        let message =
            "\(mismatch.source) is signed in as \(actual). This profile uses \(mismatch.expected ?? "another account")."
        return VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "person.crop.circle.badge.exclamationmark").font(theme.font(size: 11))
            Button("Use \(actual) here") { Task { await store.useCurrentAccount(of: mismatch.id) } }
                .buttonStyle(.link).font(theme.font(size: 11))
                .accessibilityLabel("Use \(actual) here for this profile")
                .accessibilityIdentifier("module.useCurrentAccount")
        }.foregroundStyle(.stowAmber)
            .accessibilityElement(children: .contain).accessibilityIdentifier("module.accountMismatch")
    }

    @ViewBuilder private func boardRow(_ row: BoardRow, notes: BoardNotes) -> some View {
        switch row {
        case .notes: notesSection(placing: notes)
        case .cards(let section): cardSection(section, notes: notes.underCards)
        case .window(let moduleID):
            ModuleWindowLauncher(store: store, moduleID: moduleID)
                .environment(\.stowTheme, theme.on(colors(of: moduleID)))
                .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 14)
        }
    }

    private var githubSetup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Show your pull requests?").font(theme.font(size: 13, weight: .medium))
            Text(
                "Stow can use your existing GitHub CLI login for github.com. Pull request titles and status are stored on this Mac. Notes work either way, and you can change this later in Settings."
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
        let startSecure: (() -> Void)? = store.secureNotesEnabled ? { newSecureNote() } : nil
        return pinnedSection(
            "Notes", count: heading.count, detail: heading.detail, id: BoardLayout.Section.notes.rawValue,
            animatesOn: NoteRowsKey(ids: notes.map(\.id), draftID: store.draftNoteID)
        ) {
            if let first = notes.first { NoteSummary(note: first, hidesPreview: store.hidesNotePreviews) }
        } content: {
            // Click and start typing; a started note that stays empty goes away again.
            if store.draftNoteID == nil {
                NoteComposerRow(
                    isEmpty: store.notes.isEmpty, linksPullRequests: store.base.githubEnabled, startSecure: startSecure
                ) { store.startNote() }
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
                DetachedNoteLauncher(note: note, clock: store.clock, hidesPreview: store.hidesNotePreviews) {
                    store.detachNote(note.id)
                }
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

    /// A section of cards, each followed by its notes. A card with notes always shows, like a pinned one.
    private func cardSection(_ section: BoardCardSection, notes: [ModuleItemKey: [NoteModel]]) -> some View {
        let (id, cards) = (section.id, section.cards)
        let expanded = expandedSections.contains(id)
        let keeping = Set(notes.keys)
        let layout = store.base.boardLayout
        let listed = SectionCards(cards, layout: layout, keeping: keeping, expanded: expanded)
        let limited = SectionCards(cards, layout: layout, keeping: keeping, expanded: false).moreCount > 0
        let noteCount = cards.reduce(0) { $0 + (notes[$1.id]?.count ?? 0) }
        let noteDetail = noteCount > 0 ? "\(noteCount) \(noteCount == 1 ? "note" : "notes")" : nil
        return pinnedSection(
            section.title, count: cards.count, detail: noteDetail, id: id,
            needsAttention: section.raisesAttention && !cards.isEmpty, moduleID: section.moduleID
        ) {
            SectionSummary(text: cards.prefix(2).compactMap(\.card.summary).joined(separator: " · "))
        } content: {
            if cards.isEmpty, let emptyText = section.emptyText {
                Text(emptyText).font(theme.font(size: 11)).foregroundStyle(.stowMuted).padding(.vertical, 3)
            }
            ForEach(listed.groups) { group in
                if let name = group.name {
                    GroupSubheading(name: name, accentKey: group.accentKey, count: group.count)
                }
                ForEach(group.cards) { item in
                    ModuleCardView(
                        store: store, item: item, isExpanded: store.expandedItems.contains(item.id),
                        isLoading: store.loadingDetails.contains(item.id), badge: store.badge(for: item),
                        noun: store.manifest(of: item.moduleID)?.itemNoun ?? "card",
                        source: store.name(of: item.moduleID),
                        fetchesDetails: store.manifest(of: item.moduleID)?.hasDetails == true)
                    ForEach(notes[item.id] ?? []) { note in noteRow(note).padding(.leading, 12) }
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

    /// A section with a pinned header. Changes to `animatesOn` animate its rows coming, going and moving. Notes has no
    /// module.
    private func pinnedSection<Summary: View, Content: View>(
        _ title: String, count: Int, detail: String? = nil, id: String, needsAttention: Bool = false,
        moduleID: String? = nil, animatesOn: AnyHashable? = nil, @ViewBuilder summary: () -> Summary,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let isCollapsed = store.sectionIsCollapsed(id)
        let layout = store.base.boardLayout
        // A module's own window already tells it apart, so only its cards keep their color there.
        let marked = module == nil ? moduleID : nil
        let cardColors = moduleID.flatMap(colors)
        let panel = marked == nil ? nil : cardColors
        let isNotes = id == BoardLayout.Section.notes.rawValue
        let symbol = layout.showsModuleIcons ? marked.map(store.symbol) ?? (isNotes ? "note.text" : nil) : nil
        return Section {
            VStack(alignment: .leading, spacing: 9) {
                if isCollapsed {
                    summary()
                } else {
                    content().environment(\.stowTheme, theme.on(cardColors))
                }
            }
            // A short summary or an empty section fills its panel's width too.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, panel == nil ? 18 : 9)
            .background { if let panel { PanelPart(panel: panel, isTop: false) } }
            .padding(.bottom, panel == nil ? 0 : 9)
            .animation(motion, value: animatesOn)
        } header: {
            BoardSectionHeader(
                title: title, count: count, detail: detail, isCollapsed: isCollapsed, symbol: symbol,
                source: marked.map(store.name), saysSource: panel != nil || symbol != nil,
                popOut: marked.map { id in { store.openModuleWindow(id) } }, needsAttention: needsAttention
            ) { store.toggleSection(id) }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background { if let panel { PanelPart(panel: panel, isTop: true) } }
            // A pinned header covers cards scrolling beneath it, even on a translucent board.
            .background { Rectangle().fill(.ultraThinMaterial).overlay(.stowBackground) }
        }
    }

    /// A module's panel and card colors, while Settings → Modules → Panels behind modules is on.
    private func colors(of moduleID: String) -> ModulePanel? {
        store.base.boardLayout.showsModulePanels ? theme.panel(of: moduleID) : nil
    }

    /// New secure note…, from the lock beside the Notes composer.
    private func newSecureNote() {
        guard let answer = SecureNotePrompt.run(appearance: theme.appKitAppearance) else { return }
        store.addSecureNote(title: answer.title, secret: answer.secret, expiry: answer.expiry)
    }

    private func confirmRecovery() {
        let choice = StowAlert.run(
            "Back up saved data and start recovery?",
            "Stow keeps a backup of state.json and of any note files it can’t read. Then it opens the notes and settings it can read, or starts fresh, and adds the notes you’ve written since.",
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

/// Half of the panel behind a module's section: its header has the top corners, its content the bottom ones.
private struct PanelPart: View {
    let panel: ModulePanel
    let isTop: Bool
    @Environment(\.stowTheme) private var theme

    var body: some View {
        let radius: CGFloat = 11
        // The corners and edge of the other half are drawn past the end and cut off.
        RoundedRectangle(cornerRadius: radius).fill(color(panel.fill))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(color(panel.edge)) }
            .padding(isTop ? .bottom : .top, -radius - 1)
            .clipped()
            .padding(.horizontal, 7)
            .accessibilityHidden(true)
    }

    private func color(_ hex: String) -> Color { Color(stowHex: hex).opacity(theme.effectiveBackgroundOpacity) }
}

private struct BoardSectionHeader: View {
    let title: String
    let count: Int
    /// Words after the count, such as how many notes an owner filter hides.
    var detail: String?
    let isCollapsed: Bool
    /// The module's icon, while Settings → Modules → Module icons is on.
    var symbol: String?
    /// The name of the module that fills the section.
    var source: String?
    /// VoiceOver says the module while its panel or icon shows it.
    var saysSource = false
    /// Opens the module in its own window.
    var popOut: (() -> Void)?
    @Environment(\.stowTheme) private var theme
    var needsAttention = false
    var toggle: () -> Void
    @State private var isHovered = false
    @StowMotion private var motion

    var body: some View {
        let popOutLabel = "Open \(source ?? title) in its own window"
        Button {
            withAnimation(motion) { toggle() }
        } label: {
            row
        }.buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
            .accessibilityAddTraits(.isHeader)
            .accessibilityActions { if let popOut { Button(popOutLabel, action: popOut) } }
            .help("\(isCollapsed ? "Expand" : "Collapse") \(title)")
            .overlay(alignment: .trailing) {
                if let popOut, isHovered {
                    CardIconButton(
                        symbol: "arrow.up.right.square", label: popOutLabel, identifier: "section.popOut",
                        action: popOut)
                }
            }
            .onHover { isHovered = $0 }
            .contextMenu { if let popOut { Button(popOutLabel, action: popOut) } }
    }

    private var label: String {
        let named = saysSource && source != title ? source : nil
        return [title, "\(count)", detail, named].compactMap(\.self).joined(separator: ", ")
    }

    private var row: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right").font(theme.font(size: 8, weight: .semibold))
                .rotationEffect(.degrees(isCollapsed ? 0 : 90)).frame(width: 9)
            if let symbol {
                Image(systemName: symbol).font(theme.font(size: 10)).foregroundStyle(.stowMuted).frame(width: 14)
            }
            Text(title).font(theme.font(size: 11, weight: .semibold))
            Text(verbatim: "\(count)").font(theme.font(size: 10)).foregroundStyle(.stowMuted)
            if let detail { Text(verbatim: "· \(detail)").font(theme.font(size: 10)).foregroundStyle(.stowMuted) }
            if needsAttention && isCollapsed { Circle().fill(.stowAmber).frame(width: 4, height: 4) }
            Spacer()
        }.padding(.vertical, 3).contentShape(Rectangle())
    }
}

/// The top row of a module's own window, in the style of the board's.
private struct ModuleWindowHeader: View {
    let store: AppStore
    let profile: ProfileHandle
    let moduleID: String
    @Environment(\.stowTheme) private var theme
    @Environment(\.windowChrome) private var chrome

    var body: some View {
        let name = store.name(of: moduleID)
        let isOnTop = store.base.moduleWindows[moduleID]?.isAlwaysOnTop ?? true
        HStack(spacing: 7) {
            if store.base.boardLayout.showsModuleIcons {
                Image(systemName: store.symbol(of: moduleID)).font(theme.font(size: 13))
                    .foregroundStyle(.stowMuted).accessibilityHidden(true)
            }
            Text(verbatim: name).font(theme.font(size: 13, weight: .semibold)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if profile.showsIdentity, let entry = profile.entry {
                Text(verbatim: entry.name).font(theme.font(size: 10, weight: .medium)).foregroundStyle(.stowMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if moduleID == GitHubModuleID.module, store.showsOwnerControl { OwnerControl(store: store) }
            if store.run(of: moduleID).isRefreshing {
                ProgressView().controlSize(.mini).scaleEffect(0.7).frame(width: 20)
                    .accessibilityLabel("Refreshing \(name)")
            } else {
                QuietIconButton(symbol: "arrow.clockwise", label: "Refresh \(name)") {
                    Task { await store.refreshNow(moduleID) }
                }
            }
            QuietIconButton(symbol: isOnTop ? "pin.fill" : "pin", label: "Always on top", scale: .small) {
                store.toggleModuleAlwaysOnTop(moduleID)
            }.accessibilityValue(isOnTop ? "On" : "Off")
        }.windowHeaderRow(chrome, horizontal: 15, vertical: 8)
    }
}

/// The line a module leaves on the board while it has its own window, laid out like a detached note's.
private struct ModuleWindowLauncher: View {
    let store: AppStore
    let moduleID: String
    @Environment(\.stowTheme) private var theme

    var body: some View {
        let name = store.name(of: moduleID)
        let (summary, needsAttention) = store.windowSummary(of: moduleID)
        let putBack = "Put \(name) back on the board"
        Button {
            store.openModuleWindow(moduleID)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.right.square").font(theme.font(size: 9, weight: .medium))
                    .foregroundStyle(.stowMuted).frame(width: 9)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: name).font(theme.font(size: 11, weight: .semibold)).lineLimit(1)
                        if needsAttention { Circle().fill(.stowAmber).frame(width: 4, height: 4) }
                    }
                    if !summary.isEmpty {
                        Text(verbatim: summary).font(theme.font(size: 10)).foregroundStyle(.stowMuted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Text("Open").font(theme.font(size: 10)).foregroundStyle(.stowMuted)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(.stowSurface, in: RoundedRectangle(cornerRadius: 9))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.035)) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityHint("Shows the module's window")
            .accessibilityIdentifier("module.window")
            .accessibilityActions { Button(putBack) { store.closeModuleWindow(moduleID) } }
            .contextMenu { Button(putBack) { store.closeModuleWindow(moduleID) } }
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
    let hidesPreview: Bool
    var body: some View { SectionSummary(text: hidesPreview ? "Previews hidden" : note.boardTitle) }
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

/// What the board's footer says.
enum BoardFooter: Equatable {
    /// No module is on.
    case notesOnly
    /// GitHub is on and last refreshed then.
    case updated(Date)
    case saved
}

extension BoardFooter {
    @MainActor init(store: AppStore) {
        if store.enabledModules.isEmpty {
            self = .notesOnly
        } else if store.base.githubEnabled, let refreshed = store.base.lastRefreshAt {
            self = .updated(refreshed)
        } else {
            self = .saved
        }
    }
}

/// An owner's or repository's name and card count above its cards while the board groups them.
private struct GroupSubheading: View {
    let name: String
    /// Set while the board groups by repository; its name takes the cards' accent color.
    let accentKey: String?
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

    private var title: Text {
        guard let accentKey, let slash = name.firstIndex(of: "/") else { return Text(verbatim: name) }
        let color = Color(stowHex: RepositoryColor.hex(forKey: accentKey, onSurface: theme.settings.colors.surface))
        return Text(verbatim: String(name[..<slash])) + Text(verbatim: String(name[slash...])).foregroundStyle(color)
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
