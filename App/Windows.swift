import AppKit
import StowCore
import SwiftUI

/// Where a panel's window buttons sit, so a header can share the title bar row with them.
struct WindowChrome: Equatable, Sendable {
    /// Space to leave before the first header item; zero outside a panel.
    var leadingInset: CGFloat = 0
    /// Height of the title bar row; zero outside a panel.
    var titlebarHeight: CGFloat = 0
    var isInline: Bool { titlebarHeight > 0 }

    init(leadingInset: CGFloat = 0, titlebarHeight: CGFloat = 0) {
        self.leadingInset = leadingInset
        self.titlebarHeight = titlebarHeight
    }

    /// Measures a window whose content runs under its transparent title bar.
    @MainActor init(window: NSWindow) {
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let trailing = buttons.compactMap { window.standardWindowButton($0)?.frame.maxX }.max() ?? 0
        leadingInset = trailing > 0 ? trailing + 10 : 0
        titlebarHeight = max(0, window.frame.height - window.contentLayoutRect.height)
    }
}

extension EnvironmentValues {
    @Entry var windowChrome = WindowChrome()
}

/// Lets the empty parts of a header move the window, as a title bar does.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                // Follow the system's title bar double-click setting.
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "Minimize": window.miniaturize(nil)
                case "None": break
                default: window.zoom(nil)
                }
                return
            }
            window.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

extension View {
    /// Lays out a window's top row. In a panel it shares the title bar row: it starts after the window buttons,
    /// matches the title bar's height, and its empty space moves the window. Elsewhere it keeps its own padding.
    func windowHeaderRow(_ chrome: WindowChrome, horizontal: CGFloat, vertical: CGFloat) -> some View {
        self
            .padding(.leading, chrome.isInline ? max(horizontal, chrome.leadingInset) : horizontal)
            .padding(.trailing, horizontal)
            .padding(.vertical, chrome.isInline ? 0 : vertical)
            .frame(height: chrome.isInline ? chrome.titlebarHeight : nil)
            .background { if chrome.isInline { WindowDragArea() } }
    }
}

final class StowPanel: NSPanel {
    var noteID: UUID?
    /// Set on a module's own window.
    var moduleID: String?
    var onPaste: ((String) -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
            event.charactersIgnoringModifiers?.lowercased() == "v", !(firstResponder is NSTextView),
            let value = SecretClipboard.pastableText()
        {
            onPaste?(value)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    @objc func paste(_ sender: Any?) {
        if let value = SecretClipboard.pastableText() { onPaste?(value) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private(set) var manager: ProfileManager?
    /// Held for the process lifetime; a second Stow on the same data folder hands over to this one.
    private var instanceLock: StateLock?
    private var profilesMenu = NSMenu(title: "Profiles")
    /// The menu bar's Profiles item, hidden while one profile looks as Stow did before profiles.
    private var profilesMenuItem: NSMenuItem?
    /// Menu items whose titles name the active profile once several exist: base title, then the item.
    private var profileTitled: [(base: String, join: String, item: NSMenuItem)] = []
    /// Edit → Checklist and Mark as checked, with the divider before them.
    private var checklistItems: [NSMenuItem] = []

    /// The active profile's store and windows.
    var store: AppStore! { manager?.activeSession?.store }
    var board: StowPanel! { manager?.activeSession?.board }
    var noteWindows: [UUID: StowPanel] { manager?.activeSession?.noteWindows ?? [:] }
    var moduleWindows: [String: StowPanel] { manager?.activeSession?.moduleWindows ?? [:] }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Hosted unit tests construct their own app delegate with temporary state.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        var stateURL = StateRepository.defaultURL
        var demo = false
        #if DEBUG
            var hasIsolatedState = false
            let arguments = ProcessInfo.processInfo.arguments
            // The folder after --stow-testing-state becomes the data folder, and it can never be the normal one.
            if let index = arguments.firstIndex(of: "--stow-testing-state"), arguments.count > index + 1 {
                let path = arguments[index + 1]
                let proposed = URL(fileURLWithPath: path).appendingPathComponent("state.json")
                if path.hasPrefix("/"), !path.hasPrefix("--"),
                    proposed.resolvingSymlinksInPath().standardizedFileURL
                        != StateRepository.defaultURL.resolvingSymlinksInPath().standardizedFileURL
                {
                    hasIsolatedState = true
                    stateURL = proposed
                    // A run with synthetic state keeps secure notes' secrets out of the Keychain.
                    SecretStores.make = { _ in InMemorySecretStore() }
                    demo = arguments.contains("--stow-demo")
                    if let load = arguments.firstIndex(of: "--stow-demo-load") {
                        let counts = arguments.dropFirst(load + 1).first?.split(separator: ",").compactMap { Int($0) }
                        if let counts, counts.count == 2, counts.allSatisfy({ $0 >= 0 }) {
                            DemoContent.load = (counts[0], counts[1])
                            demo = true
                        } else {
                            hasIsolatedState = false
                        }
                    }
                }
            }
            let smoke = arguments.contains("--stow-smoke-test")
            if (arguments.contains("--stow-testing-state") || smoke || arguments.contains("--stow-demo")
                || arguments.contains("--stow-demo-load")) && !hasIsolatedState
            {
                NSApp.terminate(nil)
                return
            }
            // A smoke run may capture views, so it must start with fresh synthetic state.
            if smoke && (!demo || FileManager.default.fileExists(atPath: stateURL.path)) {
                NSApp.terminate(nil)
                return
            }
        #endif
        let move = MoveArguments(ProcessInfo.processInfo.arguments)
        if let movedFrom = move.movedFrom {
            // A copy just moved to Applications starts once the copy that moved it has quit and let go of its lock.
            Task {
                _ = await ProcessExit.wait(for: movedFrom, timeout: 15)
                start(stateURL: stateURL, demo: demo, move: move)
            }
        } else {
            start(stateURL: stateURL, demo: demo, move: move)
        }
    }

    /// Takes the instance lock, offers the move to Applications, and opens the profiles.
    private func start(stateURL: URL, demo: Bool, move: MoveArguments) {
        let dataFolder = stateURL.deletingLastPathComponent()
        switch StateLock.acquire(named: StateLock.instanceFilename, in: dataFolder) {
        case .acquired(let lock): instanceLock = lock
        // A folder that can't be locked, such as one on a volume without flock, runs unguarded.
        case .unavailable: break
        case .heldByAnotherProcess:
            // Another Stow already runs on this data folder. Hand over to it instead of competing.
            Self.activateRunningCopy()
            NSApp.terminate(nil)
            return
        case .failed:
            Self.reportLockFailure(dataFolder)
            NSApp.terminate(nil)
            return
        }
        Task {
            // Release builds only.
            #if !DEBUG
                if move.movedFrom == nil, await MoveToApplications.offerIfNeeded() {
                    NSApp.terminate(nil)
                    return
                }
            #endif
            guard await prepare(stateURL: stateURL, isDemo: demo), let manager else {
                // Another process, such as an older build, has the profiles open: hand over to it. With no profile
                // to list, or only ones whose locks fail, the manager has already said so.
                if let manager = self.manager, !manager.profiles.isEmpty, !manager.startReportedLockFailure {
                    Self.activateRunningCopy()
                }
                NSApp.terminate(nil)
                return
            }
            #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--stow-smoke-test") {
                    await runSmokeTest()
                    return
                }
            #endif
            Task { await MoveToApplications.finishMove(move) }
            for session in manager.sessions.values { await session.store.refresh() }
        }
    }

    /// Opens the profiles of the data folder, the folder holding `stateURL`. Returns false when no profile could
    /// open because other processes hold their locks. Tests pass a catalog whose Trash is their own.
    @discardableResult
    func prepare(
        stateURL: URL, isDemo: Bool, catalog: ProfileCatalog? = nil,
        updateFetch: @escaping UpdateMonitor.Fetch = UpdateMonitor.github
    ) async -> Bool {
        let manager = ProfileManager(
            dataFolder: stateURL.deletingLastPathComponent(), isDemo: isDemo, catalog: catalog,
            updateFetch: updateFetch)
        self.manager = manager
        manager.onProfilesChange = { [weak self] in self?.rebuildProfilesMenu() }
        installMenus()
        guard await manager.start() else { return false }
        DispatchQueue.main.async { LaunchMetrics.firstBoardVisible() }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        manager?.desktop.refreshLoginItem()
        // A profile put back from the Trash, or moved in Finder, appears or goes from the menus. A list that
        // cannot be read now stays as it was.
        if let manager { Task { try? await manager.reloadProfiles() } }
        for session in manager?.sessions.values.filter({ $0.store.isLoaded }) ?? [] {
            let store = session.store
            Task {
                _ = await store.flush()
                await store.refreshOnActivation()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let manager else { return false }
        manager.reopenMostRecent()
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let dock = NSMenu()
        if let manager, manager.profiles.count > 1 {
            for entry in manager.profiles { dock.addItem(profileItem(entry, in: manager, shortcut: nil)) }
            dock.addItem(.separator())
        }
        item("New profile…", #selector(newProfile), "", in: dock)
        return dock
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshTitles()
        let showsChecklists = store?.showsChecklists == true
        for item in checklistItems { item.isHidden = !showsChecklists }
        if menu === profilesMenu { rebuildProfilesMenu() }
    }

    @objc private func newProfile() { manager?.requestNewProfile() }
    @objc private func switchToProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let manager else { return }
        Task { await manager.switchTo(id) }
    }
    @objc private func nextProfile() {
        guard let manager else { return }
        Task { await manager.switchRelative(1) }
    }
    @objc private func previousProfile() {
        guard let manager else { return }
        Task { await manager.switchRelative(-1) }
    }

    /// A profile's menu item: checked when visible, a dash when hidden, plain when closed.
    private func profileItem(_ entry: ProfileEntry, in manager: ProfileManager, shortcut: String?) -> NSMenuItem {
        let item = NSMenuItem(title: entry.name, action: #selector(switchToProfile), keyEquivalent: shortcut ?? "")
        item.target = self
        item.representedObject = entry.id
        if shortcut != nil { item.keyEquivalentModifierMask = [.control, .option] }
        item.state = manager.menuState(of: entry.id)
        return item
    }

    /// The Profiles menu lists every profile in order. The first nine carry ⌃⌥1 to ⌃⌥9, and Next and Previous
    /// use ⌃⌥] and ⌃⌥[. These are menu key equivalents, so they work only while Stow is the active app. The menu
    /// shows once a second profile exists, or always with Always show profile name. Until then it is hidden and
    /// carries no shortcuts, since AppKit still honors those of a hidden menu, so one profile looks and behaves as
    /// Stow did before profiles.
    private func rebuildProfilesMenu() {
        guard let manager else { return }
        let shows = manager.showsProfileNames
        profilesMenuItem?.isHidden = !shows
        profilesMenu.removeAllItems()
        for (position, entry) in manager.profiles.enumerated() {
            let shortcut = shows && position < 9 ? String(position + 1) : nil
            profilesMenu.addItem(profileItem(entry, in: manager, shortcut: shortcut))
        }
        profilesMenu.addItem(.separator())
        if manager.profiles.count > 1 {
            for (title, selector, key) in [
                ("Next profile", #selector(nextProfile), "]"), ("Previous profile", #selector(previousProfile), "["),
            ] {
                item(title, selector, key, in: profilesMenu).keyEquivalentModifierMask = [.control, .option]
            }
            profilesMenu.addItem(.separator())
        }
        item("New profile…", #selector(newProfile), "", in: profilesMenu)
    }

    /// With several profiles, New note, Refresh board, Settings…, and Show board name the profile they act on.
    private func refreshTitles() {
        let name = manager.flatMap { $0.showsProfileNames ? $0.activeSession?.entry.name : nil }
        for entry in profileTitled {
            guard let name else {
                entry.item.title = entry.base
                continue
            }
            let ellipsis = entry.base.hasSuffix("…")
            let base = ellipsis ? String(entry.base.dropLast()) : entry.base
            entry.item.title = "\(base) \(entry.join) \(name)" + (ellipsis ? "…" : "")
        }
    }

    private static func activateRunningCopy() {
        let current = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != current }
        // Prefer the same installed copy; a development build may share the bundle identifier.
        if let other = others.first(where: { $0.bundleURL == Bundle.main.bundleURL }) ?? others.first {
            other.activate(options: [])
        } else {
            StowAlert.run(
                "Stow is already open", "Another Stow process is using this data. Quit it, then open Stow again.",
                buttons: ["OK"])
        }
    }

    /// Says that the data folder's lock file can't be used, before Stow quits.
    private static func reportLockFailure(_ dataFolder: URL) {
        let lockFile = dataFolder.appendingPathComponent(StateLock.instanceFilename).path as NSString
        StowAlert.run(
            "Stow can’t lock its data folder",
            "Stow will quit. Check that \(lockFile.abbreviatingWithTildeInPath) is an ordinary file you own, then open Stow again.",
            buttons: ["Quit"])
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        SecretClipboard.clear()
        // With every profile closed there is nothing to save, but the quit still records that none is open.
        guard let manager, let quitting = manager.prepareToQuit() else { return .terminateNow }
        Task.detached {
            let results = await quitting.value
            // AppKit waits in a nested run loop during termination; a main-queue Task
            // can be blocked there. Deliver the reply as a run-loop source instead.
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    let failed = Set(results.filter { !$0.value }.keys)
                    guard !failed.isEmpty else { return NSApp.reply(toApplicationShouldTerminate: true) }
                    let failedNames = manager.profiles.filter { failed.contains($0.id) }.map(\.name)
                    // A single profile reads as Stow always has; with names showing, it names the failed ones.
                    var message = "Some changes could not be saved"
                    if manager.showsProfileNames, !failedNames.isEmpty {
                        let names = ListFormatter.localizedString(byJoining: failedNames)
                        message = "Some changes in \(names) could not be saved"
                    }
                    let quit =
                        StowAlert.run(
                            message,
                            "Keep Stow open to preserve notes currently in memory, or quit without saving those changes.",
                            buttons: ["Keep open", "Quit without saving"]) == 1
                    if !quit { manager.cancelTermination() }
                    NSApp.reply(toApplicationShouldTerminate: quit)
                }
            }
        }
        return .terminateLater
    }

    /// Records a moved window's frame through the profile that owns it. Windows report moves to their profile
    /// directly, so only tests call this.
    func windowDidMove(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        manager?.session(owning: window)?.windowDidMove(notification)
    }

    /// New secure note… shows only while the active profile has secure notes on, and the refresh while a module is on.
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let store = manager?.activeSession?.store
        let isOn: Bool
        switch item.action {
        case #selector(newSecureNote): isOn = store?.secureNotesEnabled == true
        case #selector(refresh): isOn = store?.enabledModules.isEmpty == false
        default: return true
        }
        item.isHidden = !isOn
        return isOn
    }

    @objc func showBoard() { manager?.activeSession?.showBoard() }
    @objc func newNote() {
        guard let session = manager?.activeSession else { return }
        session.showBoard()
        session.store.addNote()
    }
    @objc func newSecureNote() {
        guard let session = manager?.activeSession, session.store.secureNotesEnabled else { return }
        session.showBoard()
        // A profile still loading or needing recovery shows its board, which says why.
        guard session.store.isLoaded, !session.store.storageNeedsRecovery, !session.store.isRestoringBackup else {
            return
        }
        let appearance = session.store.theme.snapshot.appKitAppearance
        guard let answer = SecureNotePrompt.run(appearance: appearance) else { return }
        session.store.addSecureNote(title: answer.title, secret: answer.secret, expiry: answer.expiry)
    }
    @objc func refresh() {
        guard let store = manager?.activeSession?.store else { return }
        Task { await store.refreshBoard() }
    }
    @objc func showSettings() { manager?.activeSession?.showSettings() }
    /// Asks GitHub now, with daily checks on or off, and says what it found.
    @objc func checkForUpdates() {
        guard let updates = manager?.updates else { return }
        Task { await updates.checkAndReport() }
    }

    private func installMenus() {
        profileTitled = []
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(
            withTitle: "About Stow", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "")
        item("Check for updates…", #selector(checkForUpdates), "", in: app)
        app.addItem(.separator())
        item("Settings…", #selector(showSettings), ",", in: app, names: "for")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Stow", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Stow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = app
        main.addItem(appItem)
        let file = NSMenu(title: "File")
        item("New note", #selector(newNote), "n", in: file, names: "in")
        item("New secure note…", #selector(newSecureNote), "N", in: file, names: "in")
        item("New profile…", #selector(newProfile), "", in: file)
        item("Refresh board", #selector(refresh), "r", in: file, names: "in")
        file.addItem(withTitle: "Close window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(withTitle: "File", action: nil, keyEquivalent: "").submenu = file
        let edit = NSMenu(title: "Edit")
        for (title, selector, key) in [
            ("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"),
            ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select all", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        // Shown while the active profile has checklists on.
        checklistItems = [.separator()]
        for (title, selector, key) in [
            ("Checklist", #selector(NoteTextView.toggleChecklist(_:)), "L"),
            ("Mark as checked", #selector(NoteTextView.toggleChecked(_:)), "U"),
        ] {
            checklistItems.append(NSMenuItem(title: title, action: selector, keyEquivalent: key))
        }
        for item in checklistItems { edit.addItem(item) }
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        let windows = NSMenu(title: "Window")
        item("Show board", #selector(showBoard), "0", in: windows, names: "in")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        main.addItem(withTitle: "Window", action: nil, keyEquivalent: "").submenu = windows
        // The Profiles menu sits before Window, as the menus that list windows usually do.
        profilesMenu = NSMenu(title: "Profiles")
        let profilesItem = main.insertItem(
            withTitle: "Profiles", action: nil, keyEquivalent: "", at: main.items.count - 1)
        profilesItem.submenu = profilesMenu
        profilesMenuItem = profilesItem
        for menu in [app, file, edit, profilesMenu, windows] { menu.delegate = self }
        rebuildProfilesMenu()
        NSApp.mainMenu = main
        NSApp.windowsMenu = windows
    }

    @discardableResult
    private func item(
        _ title: String, _ action: Selector, _ key: String, in menu: NSMenu, names join: String? = nil
    ) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        if let join { profileTitled.append((title, join, item)) }
        return item
    }
}

@MainActor
func restoredFrame(_ stored: WindowFrame?, fallback: NSRect, minimum: NSSize) -> NSRect {
    restoredWindowFrame(
        stored, fallback: fallback, minimum: minimum, screens: NSScreen.screens.map(\.visibleFrame),
        defaultScreen: NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800))
}
