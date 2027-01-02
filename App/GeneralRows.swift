import AppKit
import Carbon.HIToolbox
import StowCore
import SwiftUI

// MARK: General

extension SettingsCatalog {
    /// Opening at login, the menu bar, the quick note shortcut and update checks. All are off until the person turns
    /// them on.
    var general: [SettingsSection] {
        var sections: [SettingsSection] = []
        // The demo reaches nothing outside its folder.
        if let manager = profile.manager, !manager.isDemo {
            sections.append(SettingsSection(.general, desktopEntries(manager.desktop)))
        }
        let updates = SettingsEntry.toggle(
            "updates.checksForUpdates", "Check for updates",
            hint:
                "Asks GitHub once a day whether a newer Stow is out, and again within the hour after a check fails. Nothing is downloaded.",
            keywords: "new version release",
            get: { profile.manager?.updates.settings.checksForUpdates ?? false },
            set: { checks in
                guard let updates = profile.manager?.updates else { return }
                Task { try? await updates.setChecksForUpdates(checks) }
            }
        ) {
            if let problem = profile.manager?.updates.problem { SettingsMessage(text: problem, color: .stowRed) }
        }
        return sections + [SettingsSection(.general, title: "Updates", [updates])]
    }

    private func desktopEntries(_ desktop: DesktopController) -> [SettingsEntry] {
        /// Remembers which setting is changing, so that it says why when the change doesn't take.
        func change(_ id: String, _ change: @escaping @MainActor () async -> Void) {
            state.changedDesktopSetting = id
            Task { await change() }
        }
        let (login, menuBar, shortcut) = ("desktop.opensAtLogin", "desktop.showsMenuBarItem", SettingsState.shortcutID)
        return [
            .toggle(
                login, "Open at login", keywords: "desktop startup start launch automatically login items",
                get: { desktop.opensAtLogin },
                set: { opens in
                    state.changedDesktopSetting = login
                    desktop.setOpensAtLogin(opens)
                }
            ) {
                LoginItemNotice(desktop: desktop)
                DesktopProblem(desktop: desktop, state: state, id: login)
            },
            .toggle(
                menuBar, "Show in menu bar", hint: "New note, Show board, and the active profile’s recent notes.",
                keywords: "desktop icon status item", get: { desktop.settings.showsMenuBarItem },
                set: { shows in change(menuBar) { await desktop.setShowsMenuBarItem(shows) } }
            ) {
                DesktopProblem(desktop: desktop, state: state, id: menuBar)
            },
            .control(
                shortcut, "Quick note shortcut", hint: "Opens a new note in its own window from any app.",
                keywords: "desktop hotkey hot key keyboard global"
            ) {
                ShortcutRecorder(shortcut: desktop.settings.quickNoteShortcut) { recorded in
                    change(shortcut) {
                        await desktop.setQuickNoteShortcut(recorded)
                        Announcement.post(desktop.problem ?? "Recorded \(recorded.title)")
                    }
                }
                if desktop.settings.quickNoteShortcut != nil {
                    Button("Clear") { change(shortcut) { await desktop.setQuickNoteShortcut(nil) } }
                }
            } detail: {
                DesktopProblem(desktop: desktop, state: state, id: shortcut)
            },
        ]
    }
}

/// Says that macOS waits for the person to allow Stow in Login Items.
private struct LoginItemNotice: View {
    let desktop: DesktopController

    var body: some View {
        Group {
            if desktop.loginNeedsApproval {
                HStack {
                    SettingsMessage(text: "Stow waits for you to allow it in Login Items.")
                    Spacer()
                    Button("Open Login Items") { desktop.openLoginItemsSettings() }
                }
            }
        }.onAppear { desktop.refreshLoginItem() }
    }
}

/// Why the last desktop change didn't take, under the setting it was for.
private struct DesktopProblem: View {
    let desktop: DesktopController
    let state: SettingsState
    let id: String

    var body: some View {
        if let problem = desktop.problem, state.changedDesktopSetting == id {
            SettingsMessage(text: problem, color: .stowRed)
            if problem.contains("Login Items") {
                Button("Open Login Items") { desktop.openLoginItemsSettings() }
            }
        }
    }
}

/// A button that records the next key pressed with Command, Option, or Control. Escape stops recording.
struct ShortcutRecorder: View {
    let shortcut: Shortcut?
    let onRecord: (Shortcut) -> Void
    @State private var isRecording = false
    /// What the last key pressed still needs.
    @State private var advice: String?
    @State private var monitor: Any?

    var body: some View {
        Button(title) { isRecording ? stop() : start() }
            .accessibilityLabel("Quick note shortcut")
            .accessibilityValue(shortcut?.title ?? "None")
            .accessibilityHint(isRecording ? "Press the shortcut, or Escape to stop" : "Records a new shortcut")
            .accessibilityIdentifier("desktop.quickNoteShortcut")
            .onDisappear { stop() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private var title: String {
        if isRecording { return advice ?? "Press a shortcut…" }
        return shortcut?.title ?? "Record shortcut"
    }

    private func start() {
        isRecording = true
        advice = nil
        Announcement.post("Press a shortcut, or Escape to stop")
        let window = NSApp.keyWindow
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Keys typed in another window are that window's.
            guard event.window === window else {
                stop()
                return event
            }
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
            } else if let recorded = Self.shortcut(from: event) {
                advice = Self.advice(for: recorded)
                if advice == nil {
                    stop()
                    onRecord(recorded)
                }
            } else {
                advice = "Add ⌘, ⌥, or ⌃"
            }
            if let advice { Announcement.post(advice) }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        advice = nil
    }

    /// The shortcut with the key that has this name on the keyboard in use, or nil when no key does.
    static func shortcut(named name: ShortcutName) -> Shortcut? {
        // With Shift, the 5 key types another character, so it's also looked for without.
        for flags in name.modifiers.contains(.shift) ? [CGEventFlags.maskShift, []] : [[]] {
            for code in 0..<CGKeyCode(128) where !keypadCharacters.contains(Int(code)) {
                guard let pressed = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { continue }
                pressed.flags = flags
                // Reading the characters of a modifier key's event throws.
                guard let event = NSEvent(cgEvent: pressed), event.type == .keyDown, keyLabel(event) == name.key
                else { continue }
                return Shortcut(keyCode: code, modifiers: name.modifiers, key: name.key)
            }
        }
        return nil
    }

    /// The keypad's digits and signs, which many keyboards don't have.
    private static let keypadCharacters: Set<Int> = [
        kVK_ANSI_KeypadDecimal, kVK_ANSI_KeypadMultiply, kVK_ANSI_KeypadPlus, kVK_ANSI_KeypadDivide,
        kVK_ANSI_KeypadMinus, kVK_ANSI_KeypadEquals, kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2,
        kVK_ANSI_Keypad3, kVK_ANSI_Keypad4, kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8,
        kVK_ANSI_Keypad9,
    ]

    /// What to add to a shortcut every app already uses, such as ⌘C, or nil when it can be recorded.
    static func advice(for shortcut: Shortcut) -> String? {
        shortcut.modifiers == .command ? "Add ⌥, ⌃, or ⇧" : nil
    }

    /// The pressed key as a shortcut, or nil without Command, Option, or Control.
    static func shortcut(from event: NSEvent) -> Shortcut? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: Shortcut.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        return Shortcut(keyCode: event.keyCode, modifiers: modifiers, key: keyLabel(event))
    }

    private static func keyLabel(_ event: NSEvent) -> String {
        let named: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_F1: "F1",
            kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
            kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14",
            kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
            kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down", kVK_Help: "Help",
            kVK_ANSI_KeypadEnter: "Enter", kVK_ANSI_KeypadClear: "Clear",
        ]
        if let name = named[Int(event.keyCode)] { return name }
        let typed = (event.charactersIgnoringModifiers ?? "").uppercased()
        // A key macOS gives a private character has no name to show, so it can't be recorded.
        return typed.unicodeScalars.contains { $0.properties.generalCategory == .privateUse } ? "" : typed
    }
}
