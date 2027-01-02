import AppKit
import StowCore
import StowExtensionSDK
import StowGitHub
import SwiftUI

/// One open profile: its lock, store, and windows. Nothing here reads another profile's state.
@MainActor
final class ProfileSession: NSObject, NSWindowDelegate {
    /// The profile as last listed. A new name reaches the window titles.
    var entry: ProfileEntry {
        didSet { if entry.name != oldValue.name { applyTitles() } }
    }
    /// What the profile's views read about it and the profile actions they offer.
    let profile: ProfileHandle
    let store: AppStore
    private(set) var board: StowPanel!
    private(set) var noteWindows: [UUID: StowPanel] = [:]
    /// The windows of modules shown apart from the board, by module ID.
    private(set) var moduleWindows: [String: StowPanel] = [:]
    var settingsWindow: NSWindow?
    /// Whether the profile's windows are ordered out while it stays open.
    private(set) var isHidden = false
    /// Set when the session closes or stops. Its windows are gone and its store never saves again; the lock goes
    /// once a closing profile's final save is done.
    private(set) var isStopped = false
    /// Window titles carry the profile name once names show, so the Window menu, Mission Control, and VoiceOver
    /// can tell profiles apart. Otherwise they read "Stow" and "Stow settings", and a note's window its title.
    var showsName = false {
        didSet { if showsName != oldValue { applyTitles() } }
    }
    /// Called when one of the profile's windows becomes key.
    var onActivate: (() -> Void)?
    /// Held while the profile is open; another writer of this folder would revert its changes.
    private var lock: StateLock?
    private var isRestoring = false
    /// The windows `hide()` ordered out, ordered back in by `show()`.
    private var hiddenWindows: [NSWindow] = []

    /// Takes the profile's `.stow.lock`. Throws `.inUse` when another holder has it and `.unwritable` when it fails.
    /// Callers check their own open sessions first, because a second lock on the same file fails even within one
    /// process.
    init(
        entry: ProfileEntry, profile: ProfileHandle, dataFolder: URL, isDemo: Bool, githubClient: (any GitHubClient)?,
        githubClientFactory: (@MainActor (URL) -> any GitHubClient)? = nil,
        accessoryProviders: [any AccessoryProvider]
    ) throws {
        let stateURL = entry.folder.appendingPathComponent("state.json")
        switch StateLock.acquire(forStateAt: stateURL) {
        case .acquired(let held): lock = held
        // A folder that cannot be locked, such as one on a volume without flock, is written unguarded.
        case .unavailable: break
        case .heldByAnotherProcess: throw ProfileError.inUse
        case .failed: throw ProfileError.unwritable
        }
        self.entry = entry
        self.profile = profile
        store = AppStore(
            stateURL: stateURL, dataFolder: dataFolder, isDemo: isDemo, githubClient: githubClient,
            githubClientFactory: githubClientFactory, accessoryProviders: accessoryProviders, arrival: entry.isArrival,
            arrivalKeepsSecrets: entry.hasOwnIdentity)
        super.init()
        store.onDetach = { [weak self] id in self?.showNote(id) }
        store.onDelete = { [weak self] id in
            self?.noteWindows.removeValue(forKey: id)?.orderOut(nil)
            self?.applySettingsLevel()
        }
        store.onModuleWindowsChange = { [weak self] in self?.updateModuleWindows() }
        store.onShowModule = { [weak self] id in self?.showModule(id) }
        store.onAppearanceChange = { [weak self] in self?.applyWindowAppearance() }
        store.onBoardLevelChange = { [weak self] in self?.applyBoardLevel() }
        store.onPreviewsChange = { [weak self] in self?.applyTitles() }
        store.onRestoreWindows = { [weak self] in self?.restoreWindows() }
    }

    /// Loads the profile, then shows its board and the notes and modules with their own windows. A profile reopened
    /// hidden is paused before it loads and keeps its windows out of sight until it shows, except always-on-top
    /// notes it keeps on screen while hidden.
    func start(hidden: Bool = false) async {
        if hidden { store.isPaused = true }
        await store.start()
        // A session stopped while its store loaded opens no windows.
        guard !isStopped else { return }
        isRestoring = true
        createBoard()
        let notes = store.notes.filter(\.isDetached).compactMap { notePanel($0.id) }
        isHidden = hidden
        updateModuleWindows()
        if hidden {
            hiddenWindows = ownWindows.filter { !staysWhileHidden($0) }
            for panel in notes where staysWhileHidden(panel) { panel.orderFront(nil) }
        } else {
            for panel in notes { panel.makeKeyAndOrderFront(nil) }
        }
        isRestoring = false
        applyWindowAppearance()
        if !hidden { showBoard() }
    }

    /// Closes the profile with a final save: stops the store and closes the windows, then waits for a save still
    /// running, writes the last state, and releases the lock, so nothing writes after the release. Detached notes
    /// stay detached, so they reopen with the profile. Callers flush first, so a failed save can keep it open.
    func close() async {
        shutDown()
        _ = await store.saveAndClose()
        releaseLock()
    }

    /// Stops at once, without a final save and without waiting for a save already running, then releases the
    /// lock. Closing a profile goes through `close()`; this is for teardown.
    func stop() {
        shutDown()
        releaseLock()
    }

    private func shutDown() {
        guard !isStopped else { return }
        isStopped = true
        hiddenWindows.removeAll()
        store.stop()
        closeBoardAndNotes()
        board = nil
        settingsWindow?.delegate = nil
        settingsWindow?.close()
        settingsWindow = nil
    }

    private func releaseLock() {
        lock?.release()
        lock = nil
    }

    func owns(_ window: NSWindow) -> Bool {
        ownWindows.contains { $0 === window }
    }

    /// Orders out the profile's windows without minimizing them, and pauses its GitHub refreshes and accessories.
    /// Always-on-top notes stay on screen when the profile keeps them while hidden.
    func hide() {
        guard board != nil, !isHidden else { return }
        isHidden = true
        store.isPaused = true
        hiddenWindows = ownWindows.filter { $0.isVisible && !staysWhileHidden($0) }
        for window in hiddenWindows { window.orderOut(nil) }
    }

    /// An always-on-top note stays on screen while its profile hides, when the profile keeps such notes.
    private func staysWhileHidden(_ window: NSWindow) -> Bool {
        guard store.base.hideKeepsAlwaysOnTopNotes, let id = (window as? StowPanel)?.noteID else { return false }
        return store.note(id)?.isAlwaysOnTop == true
    }

    /// Brings the profile's windows forward and makes its board key. A hidden profile first gets back the
    /// windows it hid, with their frames and levels, and refreshes.
    func show() {
        guard let board else { return }
        reveal()
        for window in ownWindows where window !== board && window.isVisible { window.orderFront(nil) }
        showBoard()
    }

    func showBoard() {
        guard let board else { return }
        reveal()
        board.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// A new note in its own window, ready for typing.
    func newQuickNote() {
        guard !isStopped, board != nil else { return }
        // A profile still loading or needing recovery shows its board, which says why, instead of a note it can't save.
        guard store.isLoaded, !store.storageNeedsRecovery else { return showBoard() }
        reveal()
        store.detachNote(store.addNote())
    }

    /// Shows a note: its own window when it has one, otherwise on the board with the cursor in it.
    func openNote(_ id: UUID) {
        guard let note = store.note(id) else { return }
        if note.isDetached {
            reveal()
            showNote(id)
        } else {
            if let module = store.moduleWindow(holding: id) { showModule(module) } else { showBoard() }
            store.requestFocus(id)
        }
    }

    func showModule(_ id: String) {
        guard let panel = moduleWindows[id] else { return }
        reveal()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Gives each module that shows apart from the board its window, and closes the others.
    private func updateModuleWindows() {
        // A store still loading, or a stopped session, has no board and opens no windows.
        guard board != nil else { return }
        for (id, panel) in moduleWindows where !store.isInWindow(id) {
            moduleWindows[id] = nil
            panel.delegate = nil
            panel.close()
        }
        for id in store.enabledModules where store.isInWindow(id) {
            let panel = moduleWindows[id] ?? makeModulePanel(id)
            panel.level = store.base.moduleWindows[id]?.isAlwaysOnTop == false ? .normal : .floating
            if moduleWindows.updateValue(panel, forKey: id) == nil, !isHidden { panel.orderFront(nil) }
        }
        applySettingsLevel()
    }

    private func makeModulePanel(_ id: String) -> StowPanel {
        let size = NSSize(width: 260, height: 208)
        let panel = makePanel(
            frame: restoredFrame(store.moduleFrames[id], fallback: newWindowFrame(), minimum: size),
            title: moduleTitle(id))
        panel.moduleID = id
        panel.minSize = size
        panel.contentView = describedHost(
            BoardView(store: store, profile: profile, module: id, showSettings: {}).themed(by: store.theme)
                .environment(\.windowChrome, WindowChrome(window: panel)),
            label: store.name(of: id), fillsTitleBar: true)
        return panel
    }

    /// Where a window opens the first time: near the middle of the screen, a little off the ones before it.
    private func newWindowFrame() -> NSRect {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let offset = CGFloat((noteWindows.count + moduleWindows.count) % 8) * 24
        return NSRect(x: screen.midX - 170 + offset, y: screen.midY - 190 - offset, width: 340, height: 380)
    }

    func showNote(_ id: UUID) {
        guard let panel = notePanel(id) else { return }
        panel.makeKeyAndOrderFront(nil)
        if !isRestoring { NSApp.activate(ignoringOtherApps: true) }
    }

    /// The note's window at the note's level, made the first time it is needed. It is not ordered in.
    private func notePanel(_ id: UUID) -> StowPanel? {
        guard let note = store.note(id) else { return nil }
        let panel: StowPanel
        if let existing = noteWindows[id] {
            panel = existing
        } else {
            let frame = restoredFrame(
                note.frame, fallback: newWindowFrame(), minimum: NSSize(width: 260, height: 180))
            panel = makePanel(frame: frame, title: store.windowTitle(of: note, profileName: showsName ? entry.name : nil))
            panel.noteID = id
            panel.minSize = NSSize(width: 260, height: 208)
            panel.contentView = describedHost(
                NoteView(store: store, note: note, detached: true, profile: profile).themed(by: store.theme)
                    .environment(\.windowChrome, WindowChrome(window: panel)),
                label: "Note", fillsTitleBar: true)
            noteWindows[id] = panel
        }
        panel.level = note.isAlwaysOnTop ? .floating : .normal
        applySettingsLevel()
        return panel
    }

    func showSettings() {
        guard !isStopped else { return }
        reveal()
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 690), styleMask: [.titled, .closable],
                backing: .buffered, defer: false)
            window.title = title("settings")
            window.isReleasedWhenClosed = false
            // Reopening Settings brings it to the current desktop instead of switching to its last one.
            window.collectionBehavior = [.moveToActiveSpace]
            window.contentView = describedHost(
                SettingsView(store: store, profile: profile).themed(by: store.theme), label: "Settings")
            window.center()
            window.delegate = self
            settingsWindow = window
        }
        applySettingsLevel()
        let isOpening = settingsWindow?.isVisible == false
        settingsWindow?.makeKeyAndOrderFront(nil)
        // AppKit starts a new window in its first field, which is the search.
        if isOpening { settingsWindow?.makeFirstResponder(nil) }
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidBecomeKey(_ notification: Notification) { onActivate?() }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? StowPanel else { return }
        if let id = panel.noteID {
        store.closeDetachedNote(id)
        noteWindows[id] = nil
        } else if let id = panel.moduleID {
            moduleWindows[id] = nil
            store.closeModuleWindow(id)
        }
        applySettingsLevel()
    }

    func windowDidMove(_ notification: Notification) { recordFrame(notification) }
    func windowDidResize(_ notification: Notification) { recordFrame(notification) }
    private func recordFrame(_ notification: Notification) {
        guard !isRestoring, store.isLoaded, let panel = notification.object as? StowPanel else { return }
        let rect = panel.frame
        let frame = WindowFrame(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
        if let id = panel.moduleID {
            store.saveFrame(frame, moduleID: id)
        } else {
            store.saveFrame(frame, noteID: panel.noteID)
        }
    }

    /// The board, the detached notes, the modules' own windows, and Settings once it exists.
    private var ownWindows: [NSWindow] {
        var windows: [NSWindow] = board.map { [$0] } ?? []
        windows += (Array(noteWindows.values) + Array(moduleWindows.values)).map { $0 as NSWindow }
        if let settingsWindow { windows.append(settingsWindow) }
        return windows
    }

    /// Orders back in the windows `hide()` ordered out, and resumes the store.
    private func reveal() {
        guard isHidden else { return }
        isHidden = false
        for window in hiddenWindows where owns(window) { window.orderFront(nil) }
        hiddenWindows.removeAll()
        store.isPaused = false
    }

    private func restoreWindows() {
        // A stopped session has no windows to rebuild.
        guard board != nil else { return }
        isRestoring = true
        closeBoardAndNotes()
        createBoard()
        for note in store.notes where note.isDetached { showNote(note.id) }
        updateModuleWindows()
        applyWindowAppearance()
        isRestoring = false
        showBoard()
    }

    /// Closes the board and the windows of notes and modules without marking them closed.
    private func closeBoardAndNotes() {
        for panel in Array(noteWindows.values) + Array(moduleWindows.values) {
            panel.delegate = nil
            panel.close()
        }
        noteWindows.removeAll()
        moduleWindows.removeAll()
        board?.delegate = nil
        board?.close()
    }

    private func createBoard() {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let frame = restoredFrame(
            store.boardFrame,
            fallback: NSRect(x: visible.maxX - 404, y: visible.maxY - 744, width: 380, height: 700),
            minimum: NSSize(width: 320, height: 320))
        board = makePanel(frame: frame, title: title())
        applyBoardLevel()
        board.minSize = NSSize(width: 320, height: 348)
        board.contentView = describedHost(
            BoardView(store: store, profile: profile, showSettings: { [weak self] in self?.showSettings() })
                .themed(by: store.theme)
                .environment(\.windowChrome, WindowChrome(window: board)),
            label: "Board", fillsTitleBar: true)
    }

    /// "Stow", or "Stow settings" with a suffix, using the profile's name in place of "Stow" once names show.
    private func title(_ suffix: String? = nil) -> String {
        let name = showsName ? entry.name : "Stow"
        return suffix.map { "\(name) \($0)" } ?? name
    }

    private func moduleTitle(_ id: String) -> String {
        showsName ? "\(store.name(of: id)) — \(entry.name)" : store.name(of: id)
    }

    private func applyTitles() {
        board?.title = title()
        for (id, panel) in moduleWindows { panel.title = moduleTitle(id) }
        for (id, panel) in noteWindows {
            if let note = store.note(id) {
                panel.title = store.windowTitle(of: note, profileName: showsName ? entry.name : nil)
            }
        }
        settingsWindow?.title = title("settings")
    }

    /// SwiftUI leaves the hosting view's accessibility group without a description. A panel's content fills its
    /// title bar too, so its header can share the row with the window buttons instead of sitting below it.
    private func describedHost<Content: View>(_ view: Content, label: String, fillsTitleBar: Bool = false)
        -> NSHostingView<Content>
    {
        let host = NSHostingView(rootView: view)
        host.setAccessibilityLabel(label)
        if fillsTitleBar { host.safeAreaRegions = [] }
        return host
    }

    private func makePanel(frame: NSRect, title: String) -> StowPanel {
        // Content runs under the transparent title bar so headers share a row with the window buttons.
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        let content = NSWindow.contentRect(forFrameRect: frame, styleMask: style)
        let panel = StowPanel(contentRect: content, styleMask: style, backing: .buffered, defer: false)
        panel.title = title
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.appearance = store.theme.snapshot.appKitAppearance
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .floating
        // Follow every desktop, but stay out of other apps' full-screen spaces by design.
        panel.collectionBehavior = [.canJoinAllSpaces]
        panel.delegate = self
        panel.onPaste = { [weak self] text in self?.store.pasteOutsideEditor(text) }
        return panel
    }

    private func applyBoardLevel() {
        board?.level = store.base.boardAlwaysOnTop ? .floating : .normal
        applySettingsLevel()
    }

    /// Settings shares the level of the profile's pinned windows, so a pinned board or note never covers it.
    private func applySettingsLevel() {
        let pinned =
            store.base.boardAlwaysOnTop || store.notes.contains { $0.isDetached && $0.isAlwaysOnTop }
            || moduleWindows.values.contains { $0.level == .floating }
        settingsWindow?.level = pinned ? .floating : .normal
    }

    private func applyWindowAppearance() {
        let appearance = store.theme.snapshot.appKitAppearance
        for panel in [board].compactMap({ $0 }) + Array(noteWindows.values) + Array(moduleWindows.values) {
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.appearance = appearance
            panel.contentView?.needsDisplay = true
        }
        settingsWindow?.appearance = appearance
    }
}
