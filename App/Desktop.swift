import AppKit
import Carbon.HIToolbox
import Observation
import ServiceManagement
import StowCore

/// Settings → Desktop: open at login, the menu bar item, and the quick-note shortcut, for every profile.
@MainActor @Observable
final class DesktopController {
    private(set) var settings = DesktopSettings()
    /// Why the last change didn't take; nil once one does.
    private(set) var problem: String?
    /// Whether macOS opens Stow at login, as its Login Items say.
    private(set) var opensAtLogin = false
    /// Stow is in Login Items but waits for the person to allow it there.
    private(set) var loginNeedsApproval = false
    /// Acts on the active profile; set by its manager.
    @ObservationIgnored weak var manager: ProfileManager?
    @ObservationIgnored private let catalog: ProfileCatalog
    @ObservationIgnored private let loginItem: any LoginItem
    @ObservationIgnored private let hotKey: any HotKeyRegistrar
    @ObservationIgnored private let menuBar: any MenuBarPresenter

    /// Tests replace the login item, hot key, and menu bar so none reaches macOS.
    init(
        catalog: ProfileCatalog, loginItem: any LoginItem = SMAppService.mainApp,
        hotKey: any HotKeyRegistrar = GlobalHotKey(), menuBar: any MenuBarPresenter = MenuBarItem()
    ) {
        self.catalog = catalog
        self.loginItem = loginItem
        self.hotKey = hotKey
        self.menuBar = menuBar
        readLoginItem()
    }

    /// Takes the saved settings and puts the menu bar item and shortcut in place.
    func start(with saved: DesktopSettings) {
        settings = saved
        menuBar.setShown(settings.showsMenuBarItem, menu: { [weak self] in self?.menuItems() ?? [] })
        if let shortcut = settings.quickNoteShortcut, !registerShortcut(shortcut) {
            problem = Self.takenShortcut(shortcut)
        }
    }

    func setShowsMenuBarItem(_ shows: Bool) async {
        var changed = settings
        changed.showsMenuBarItem = shows
        guard await save(changed) else { return }
        menuBar.setShown(shows, menu: { [weak self] in self?.menuItems() ?? [] })
    }

    /// Nil clears the shortcut. A shortcut macOS refuses, such as one another app holds, isn't kept.
    func setQuickNoteShortcut(_ shortcut: Shortcut?) async {
        let previous = settings.quickNoteShortcut
        if let shortcut {
            guard registerShortcut(shortcut) else {
                problem = Self.takenShortcut(shortcut)
                if let previous { _ = registerShortcut(previous) }
                return
            }
        } else {
            hotKey.unregister()
        }
        var changed = settings
        changed.quickNoteShortcut = shortcut
        if await !save(changed) {
            if let previous { _ = registerShortcut(previous) } else { hotKey.unregister() }
        }
    }

    func setOpensAtLogin(_ opens: Bool) {
        do {
            if opens { try loginItem.register() } else { try loginItem.unregister() }
            problem = nil
        } catch {
            problem =
                "macOS didn’t \(opens ? "add Stow to" : "remove Stow from") Login Items: \(error.localizedDescription) You can change it in System Settings → General → Login Items."
        }
        readLoginItem()
    }

    func openLoginItemsSettings() { loginItem.openSettings() }

    /// Reads Login Items again, after the person may have changed them in System Settings.
    func refreshLoginItem() { readLoginItem() }

    /// The menu bar item's menu, built as it opens.
    private func menuItems() -> [MenuBarEntry] {
        let session = manager?.activeSession
        var entries: [MenuBarEntry] = [
            .action("New note") { [weak self] in self?.newQuickNote() },
            .action("Show board") { session?.showBoard() },
        ]
        let recent = (session?.store.notes ?? []).filter { !$0.markdown.allSatisfy(\.isWhitespace) }
            .sorted { $0.updatedAt > $1.updatedAt }.prefix(5)
        if let session, !recent.isEmpty {
            entries.append(.separator)
            for note in recent {
                let id = note.id
                entries.append(.action(session.store.shownTitle(note)) { session.openNote(id) })
            }
        }
        entries += [.separator, .action("Settings…") { session?.showSettings() }]
        return entries
    }

    /// A new note in its own window in the active profile, ready for typing.
    func newQuickNote() {
        manager?.activeSession?.newQuickNote()
    }

    private func registerShortcut(_ shortcut: Shortcut) -> Bool {
        hotKey.register(shortcut) { [weak self] in self?.newQuickNote() }
    }

    private static func takenShortcut(_ shortcut: Shortcut) -> String {
        "macOS didn’t accept \(shortcut.title). Another app may use it; try a different shortcut."
    }

    /// Saves `changed`, keeping the old settings and saying why when it can't be written.
    private func save(_ changed: DesktopSettings) async -> Bool {
        do {
            try await catalog.setDesktopSettings(changed)
            settings = changed
            problem = nil
            return true
        } catch {
            problem =
                error as? ProfileError == .unwritable
                ? "Stow couldn’t save its desktop settings. Check that the data folder can be written to and has space."
                : profileProblem(error, name: "Stow")
            return false
        }
    }

    private func readLoginItem() {
        opensAtLogin = loginItem.status == .enabled
        loginNeedsApproval = loginItem.status == .requiresApproval
    }
}

/// Stow's entry in Login Items.
@MainActor protocol LoginItem {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
    func openSettings()
}

extension SMAppService: LoginItem {
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// Registers the one global shortcut.
@MainActor protocol HotKeyRegistrar {
    /// Returns false when macOS refuses the shortcut.
    func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void) -> Bool
    func unregister()
}

/// One global shortcut through Carbon's hot key API, which needs no Accessibility permission and sees no other keys.
@MainActor final class GlobalHotKey: HotKeyRegistrar {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private static var action: (@MainActor () -> Void)?

    func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void) -> Bool {
        unregister()
        installHandler()
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x5354_4F57), id: 1)
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode), Self.carbonModifiers(shortcut.modifiers), id, GetApplicationEventTarget(), 0,
            &reference)
        guard status == noErr, let reference else { return false }
        hotKey = reference
        Self.action = action
        return true
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        Self.action = nil
    }

    private func installHandler() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ in
                // Carbon calls on the main thread; the action runs after this handler returns.
                DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotKey.action?() } }
                return noErr
            }, 1, &pressed, nil, &handler)
    }

    private static func carbonModifiers(_ modifiers: Shortcut.Modifiers) -> UInt32 {
        var carbon = 0
        if modifiers.contains(.command) { carbon |= cmdKey }
        if modifiers.contains(.option) { carbon |= optionKey }
        if modifiers.contains(.control) { carbon |= controlKey }
        if modifiers.contains(.shift) { carbon |= shiftKey }
        return UInt32(carbon)
    }
}

/// One entry in the menu bar item's menu.
enum MenuBarEntry {
    case action(String, @MainActor () -> Void)
    case separator
}

/// Shows or removes the menu bar item.
@MainActor protocol MenuBarPresenter {
    func setShown(_ shown: Bool, menu: @escaping @MainActor () -> [MenuBarEntry])
}

/// The menu bar item: New note, Show board, recent notes, and Settings.
@MainActor final class MenuBarItem: NSObject, MenuBarPresenter, NSMenuDelegate {
    private var item: NSStatusItem?
    private var entries: @MainActor () -> [MenuBarEntry] = { [] }
    private var actions: [@MainActor () -> Void] = []

    func setShown(_ shown: Bool, menu: @escaping @MainActor () -> [MenuBarEntry]) {
        entries = menu
        guard shown != (item != nil) else { return }
        guard shown else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Stow")
        item.button?.toolTip = "Stow"
        let menu = NSMenu(title: "Stow")
        menu.delegate = self
        item.menu = menu
        self.item = item
    }

    /// Rebuilds the menu as it opens, so it lists the active profile's notes as they are now.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        actions = []
        for entry in entries() {
            switch entry {
            case .separator: menu.addItem(.separator())
            case .action(let title, let action):
                let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
                item.target = self
                item.tag = actions.count
                actions.append(action)
                menu.addItem(item)
            }
        }
    }

    @objc private func run(_ sender: NSMenuItem) {
        guard actions.indices.contains(sender.tag) else { return }
        actions[sender.tag]()
    }
}
