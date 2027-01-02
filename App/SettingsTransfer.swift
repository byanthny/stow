import AppKit
import Observation
import StowCore
import SwiftUI

extension SettingsCatalog {
    var settingsTextEntries: [SettingsEntry] {
        let transfer = state.config
        return [
            .control(
                "settings.config", "Settings",
                hint:
                    "Your settings and their defaults, to keep or share. It holds no notes, pull requests, or account details, but names the modules you added and their choices.",
                keywords: "config text dotfiles copy edit paste"
            ) {
                Button("Copy") { transfer.copy(from: profile) }.accessibilityIdentifier("settings.copyConfig")
                    .accessibilityLabel("Copy settings")
                Button("Edit…") { transfer.edit(profile) }.accessibilityIdentifier("settings.editConfig")
                    .accessibilityLabel("Edit settings as text")
            } detail: {
                if let status = transfer.status {
                    SettingsMessage(text: status).accessibilityIdentifier("settings.status")
                }
                if let problem = transfer.problem {
                    SettingsMessage(text: problem, color: .stowRed).accessibilityIdentifier("settings.problem")
                }
            },
            .control(
                "settings.file", "Settings file",
                hint:
                    "An imported file opens for a look before it applies. It never turns on GitHub, modules, update checks, or opening at login.",
                keywords: "save load open import export conf share move mac"
            ) {
                Button("Import…") { transfer.importFile(into: profile) }.accessibilityIdentifier("settings.import")
                    .accessibilityLabel("Import settings")
                Button("Export…") { transfer.exportFile(from: profile) }.accessibilityIdentifier("settings.export")
                    .accessibilityLabel("Export settings")
            },
        ]
    }
}

/// Copies, edits, imports and exports settings as text for Settings → Backup.
@MainActor @Observable
final class SettingsTransfer {
    private(set) var status: String?
    private(set) var problem: String?
    var isEditing = false
    /// The text in the editor, and why it wasn't applied.
    var source = ""
    private(set) var mistake: String?
    @ObservationIgnored private var profile: ProfileHandle?
    @ObservationIgnored private let store: AppStore

    init(store: AppStore) { self.store = store }

    func edit(_ profile: ProfileHandle) {
        report()
        guard let text = text(of: profile) else { return }
        begin(text, in: profile)
    }

    /// Opens the editor with `text`, which changes nothing until it's applied.
    func begin(_ text: String, in profile: ProfileHandle) {
        self.profile = profile
        source = text
        mistake = nil
        isEditing = true
    }

    /// What the editor's text would change, and the privacy settings it would turn off. Nil while it has a mistake.
    var preview: (changes: String, warning: String?)? {
        guard let profile else { return nil }
        let current = store.settingsConfig(for: profile.manager)
        var config = current
        guard let missing = try? config.apply(source) else { return nil }
        let changes = config.changes(from: current)
        let off = config.privacyTurnedOff(from: current)
        return (
            (changes.isEmpty ? "Changes nothing." : "Changes: \(changes.joined(separator: "; ")).") + Self.leftOut(missing),
            off.isEmpty ? nil : "This turns off \(ListFormatter.localizedString(byJoining: off))."
        )
    }

    /// Names the first few settings that aren't in this Stow.
    private static func leftOut(_ keys: [String]) -> String {
        guard !keys.isEmpty else { return "" }
        let names = keys.prefix(3).map { String($0.prefix(80)) } + (keys.count > 3 ? ["\(keys.count - 3) more"] : [])
        return " Not in this Stow, so left out: \(ListFormatter.localizedString(byJoining: names))."
    }

    /// Applies what's in the editor and closes it, or says what's wrong and changes nothing.
    func applyDraft() async {
        guard let profile else { return }
        var config = store.settingsConfig(for: profile.manager)
        let current = config
        do {
            let leftOut = Self.leftOut(try config.apply(source))
            mistake = nil
            guard store.mayReplaceTheme(with: config.appearance, isEdit: true) else { return }
            isEditing = false
            let refused = await store.apply(config, over: current, in: profile.manager)
            let isSame = store.settingsConfig(for: profile.manager) == current
            report((isSame ? "Nothing changed." : "Settings applied.") + leftOut, problem: refused)
        } catch { mistake = "Nothing has changed. \(error.localizedDescription)" }
    }

    func importFile(into profile: ProfileHandle) {
        report()
        let panel = NSOpenPanel()
        panel.title = "Import Stow settings"
        panel.allowedContentTypes = [.stowConfig, .plainText]
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? ThemeConfigTransfer.read(url), let text = String(data: data, encoding: .utf8) else {
            return report(problem: "The file could not be read. Choose a UTF-8 text file up to 1 MB.")
        }
        begin(text, in: profile)
    }

    func exportFile(from profile: ProfileHandle) {
        report()
        guard let text = text(of: profile) else { return }
        let panel = NSSavePanel()
        panel.title = "Export Stow settings"
        panel.allowedContentTypes = [.stowConfig]
        panel.allowsOtherFileTypes = true
        panel.nameFieldStringValue = "stow-settings.conf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            report("Saved settings to \(url.lastPathComponent).")
        } catch { report(problem: "The settings could not be saved. \(error.localizedDescription)") }
    }

    func copy(from profile: ProfileHandle) {
        report()
        guard let text = text(of: profile) else { return }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) {
            report("Copied.")
        } else {
            report(problem: "The settings could not be copied. Try again.")
        }
    }

    private func text(of profile: ProfileHandle) -> String? {
        do { return try store.settingsConfig(for: profile.manager).encoded() } catch {
            report(problem: "The settings could not be read. \(error.localizedDescription)")
            return nil
        }
    }

    private func report(_ status: String? = nil, problem: String? = nil) {
        self.status = status
        self.problem = problem
        let spoken = [status, problem].compactMap { $0 }
        if !spoken.isEmpty { Announcement.post(spoken.joined(separator: " ")) }
    }
}

extension AppStore {
    /// This profile's settings, and this Mac's outside the demo, as they can be shared.
    func settingsConfig(for manager: ProfileManager?) -> SettingsConfig {
        var config = SettingsConfig(base)
        config.showsChecklists = showsChecklists
        config.secureNotesEnabled = secureNotesEnabled
        config.hidesNotePreviews = hidesNotePreviews
        config.modules = optionalModules.map { module in
            let settings = module.manifest.settings
            return .init(
                id: module.id, name: module.name, settings: settings,
                values: Dictionary(
                    settings.map { ($0.id, moduleSetting($0.id, of: module.id)) }, uniquingKeysWith: { first, _ in first }))
        }
        if let manager, !manager.isDemo {
            var mac = SettingsConfig.Mac()
            mac.showsMenuBarItem = manager.desktop.settings.showsMenuBarItem
            mac.quickNoteShortcut = manager.desktop.settings.quickNoteShortcut.map(ShortcutName.init)
            mac.alwaysShowsProfileName = manager.alwaysShowsProfileName
            config.mac = mac
        }
        return config
    }

    /// Makes `config`'s settings this profile's, and this Mac's, where they differ from `current`. Returns why some
    /// didn't take.
    func apply(
        _ config: SettingsConfig, over current: SettingsConfig, in manager: ProfileManager?
    ) async -> String? {
        if config.appearance != current.appearance { applyAppearance(config.appearance) }
        if config.boardLayout != current.boardLayout {
            base.boardLayout = config.boardLayout
            changed()
        }
        setShowsChecklists(config.showsChecklists)
        setSecureNotesEnabled(config.secureNotesEnabled)
        setHidesNotePreviews(config.hidesNotePreviews)
        if config.hidesWhenSwitchingAway != current.hidesWhenSwitchingAway {
            setHidesWhenSwitchingAway(config.hidesWhenSwitchingAway)
        }
        if config.hideKeepsAlwaysOnTopNotes != current.hideKeepsAlwaysOnTopNotes {
            setHideKeepsAlwaysOnTopNotes(config.hideKeepsAlwaysOnTopNotes)
        }
        setTerminalCardKeepTime(config.terminalCardKeepTime)
        setKeepsOnlySelectedOwners(config.keepsOnlySelectedOwners)
        for module in config.modules {
            for (id, value) in module.values { setModuleSetting(id, of: module.id, to: value) }
        }
        guard let manager, let mac = config.mac, let old = current.mac else { return nil }
        return await apply(mac, over: old, in: manager)
    }

    private func apply(
        _ mac: SettingsConfig.Mac, over current: SettingsConfig.Mac, in manager: ProfileManager
    ) async -> String? {
        let desktop = manager.desktop
        var problems: [String?] = []
        if mac.showsMenuBarItem != current.showsMenuBarItem {
            await desktop.setShowsMenuBarItem(mac.showsMenuBarItem)
            if desktop.settings.showsMenuBarItem != mac.showsMenuBarItem { problems.append(desktop.problem) }
        }
        if mac.quickNoteShortcut != current.quickNoteShortcut {
            let shortcut = mac.quickNoteShortcut.flatMap(ShortcutRecorder.shortcut(named:))
            if let name = mac.quickNoteShortcut, shortcut == nil {
                problems.append("This keyboard has no key for the shortcut \(name.text).")
            } else if let shortcut, ShortcutRecorder.advice(for: shortcut) != nil {
                problems.append("\(shortcut.title) is a shortcut apps use, so it wasn’t set. Add ⌥, ⌃, or ⇧ to it.")
            } else {
                await desktop.setQuickNoteShortcut(shortcut)
                if desktop.settings.quickNoteShortcut != shortcut { problems.append(desktop.problem) }
            }
        }
        if mac.alwaysShowsProfileName != current.alwaysShowsProfileName {
            do { try await manager.setAlwaysShowProfileName(mac.alwaysShowsProfileName) } catch {
                problems.append(profileProblem(error, name: ""))
            }
        }
        return problems.isEmpty ? nil : problems.compactMap { $0 }.joined(separator: " ")
    }
}

extension View {
    /// Shows the settings editor.
    func settingsTransfer(_ transfer: SettingsTransfer) -> some View {
        modifier(SettingsTransferPresenter(transfer: transfer))
    }
}

private struct SettingsTransferPresenter: ViewModifier {
    @Bindable var transfer: SettingsTransfer

    func body(content: Content) -> some View {
        content.sheet(isPresented: $transfer.isEditing) {
            let preview = transfer.preview
            ConfigEditor(
                title: "Settings",
                hint:
                    "Edit the values or paste settings from someone else, then apply. A setting that isn’t here stays as it is.",
                id: "settings.config", source: $transfer.source, error: transfer.mistake,
                changes: preview?.changes, warning: preview?.warning
            ) {
                Task { await transfer.applyDraft() }
            } cancel: {
                transfer.isEditing = false
            }
        }
    }
}
