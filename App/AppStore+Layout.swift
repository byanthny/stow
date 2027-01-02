import StowCore

/// How each section groups its pull requests.
enum PullRequestGrouping: String, CaseIterable {
    case nothing, organization, repository

    var title: String { rawValue.capitalized }
}

extension AppStore {
    @discardableResult
    func applyAppearance(_ settings: AppearanceSettings) -> Bool {
        guard let valid = try? settings.validated() else { return false }
        base.appearance = valid
        theme.apply(valid)
        onAppearanceChange?()
        changed()
        return true
    }

    func setShowsChecklists(_ shows: Bool) {
        guard shows != showsChecklists else { return }
        showsChecklists = shows
        changed()
    }

    /// Settings → Notes → Secure notes. Turning it off leaves existing secure notes as they are.
    func setSecureNotesEnabled(_ enabled: Bool) {
        guard enabled != secureNotesEnabled else { return }
        secureNotesEnabled = enabled
        changed()
    }

    /// Settings → Notes → Hide note previews.
    func setHidesNotePreviews(_ hides: Bool) {
        guard hides != hidesNotePreviews else { return }
        hidesNotePreviews = hides
        changed()
        onPreviewsChange?()
    }

    /// A note's title where others may see it: hidden while previews are, and a secure note's own title.
    func shownTitle(_ note: NoteModel) -> String { hidesNotePreviews ? "Note" : note.boardTitle }

    /// A detached note's window title, hidden while previews are.
    func windowTitle(of note: NoteModel, profileName: String?) -> String {
        guard hidesNotePreviews else { return note.windowTitle(profileName: profileName) }
        return profileName.map { "Note — \($0)" } ?? "Note"
    }

    func toggleBoardAlwaysOnTop() {
        base.boardAlwaysOnTop.toggle()
        onBoardLevelChange?()
        changed()
    }

    func toggleSection(_ section: String) {
        base.toggleSection(section)
        changed()
    }

    func sectionIsCollapsed(_ section: String) -> Bool { base.sectionIsCollapsed(section) }

    func moveBoardSection(_ section: BoardLayout.Section, by offset: Int) {
        base.boardLayout.move(section, by: offset)
        changed()
    }

    func setVisiblePullRequests(_ count: Int) {
        guard BoardLayout.visiblePullRequestRange.contains(count) else { return }
        base.boardLayout.visiblePullRequests = count
        changed()
    }

    /// True while a module that's on fills some of the board's own sections, such as Needs you.
    var fillsBoardSections: Bool {
        enabledModules.contains { id in
            manifest(of: id)?.sections.contains { BoardLayout.Section(rawValue: $0.id) != nil } == true
        }
    }

    func resetBoardLayout() {
        base.boardLayout = BoardLayout()
        base.collapsedSections.removeAll { $0 == BoardLayout.Section.notes.rawValue }
        changed()
    }

    func setShowsBoardTitle(_ shown: Bool) {
        base.boardLayout.showsTitle = shown
        changed()
    }

    /// Grouping by organization and by repository take turns; turning one on turns the other off.
    func setGroupByOwner(_ grouped: Bool) {
        base.boardLayout.groupByOwner = grouped
        if grouped { base.boardLayout.groupByRepository = false }
        changed()
    }

    func setGroupByRepository(_ grouped: Bool) {
        base.boardLayout.groupByRepository = grouped
        if grouped { base.boardLayout.groupByOwner = false }
        changed()
    }

    /// What pull requests are grouped by. Repository wins when a file has both, as it does on the board.
    var grouping: PullRequestGrouping {
        if base.boardLayout.groupByRepository { return .repository }
        return base.boardLayout.groupByOwner ? .organization : .nothing
    }

    func setGrouping(_ grouping: PullRequestGrouping) {
        switch grouping {
        case .nothing:
            setGroupByOwner(false)
            setGroupByRepository(false)
        case .organization: setGroupByOwner(true)
        case .repository: setGroupByRepository(true)
        }
    }

    /// Settings → Modules → Panels behind modules.
    func setShowsModulePanels(_ shown: Bool) {
        base.boardLayout.showsModulePanels = shown
        changed()
    }

    /// A color for a module's panel, or for the cards on it. It's part of the theme.
    func setModuleColor(_ part: WritableKeyPath<ModuleColors, String?>, of moduleID: String, to hex: String) {
        var updated = base.appearance
        updated.moduleColors[moduleID, default: ModuleColors()][keyPath: part] = hex
        updated.name = "Custom"
        applyAppearance(updated)
    }

    /// Goes back to the colors mixed from the theme.
    func resetModuleColors(of moduleID: String) {
        var updated = base.appearance
        updated.moduleColors[moduleID] = nil
        applyAppearance(updated)
    }

    /// Settings → Modules → Module icons.
    func setShowsModuleIcons(_ shown: Bool) {
        base.boardLayout.showsModuleIcons = shown
        changed()
    }

    func setOwnerOrder(_ order: BoardLayout.OwnerOrder) {
        base.boardLayout.ownerOrder = order
        changed()
    }

    func setAlwaysShowOwnerControl(_ shown: Bool) {
        base.boardLayout.alwaysShowOwnerControl = shown
        changed()
    }

    func setHidesNotesForHiddenOwners(_ hides: Bool) {
        base.boardLayout.hidesNotesForHiddenOwners = hides
        changed()
    }

    /// Settings → Profiles → Keep always-on-top notes visible when hiding, read when this profile hides.
    func setHideKeepsAlwaysOnTopNotes(_ keeps: Bool) {
        base.hideKeepsAlwaysOnTopNotes = keeps
        changed()
    }

    /// Settings → Profiles → Hide when switching away, read from this profile when a switch leaves it.
    func setHidesWhenSwitchingAway(_ hides: Bool) {
        base.hidesWhenSwitchingAway = hides
        changed()
    }

    func setNotesStartCollapsed(_ collapsed: Bool) {
        base.boardLayout.notesStartCollapsed = collapsed
        changed()
    }
}
