import AppKit
import Carbon.HIToolbox
import StowCore
import SwiftUI

/// Settings → Desktop, which applies to every profile. Everything here is off until the person turns it on.
struct DesktopSettingsView: View {
    let desktop: DesktopController
    let showsEveryProfile: Bool
    @Environment(\.stowTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Desktop").font(theme.font(size: 14, weight: .semibold))
            SettingsToggle(
                "Open at login", identifier: "desktop.opensAtLogin",
                isOn: Binding(get: { desktop.opensAtLogin }, set: { desktop.setOpensAtLogin($0) }))
            if desktop.loginNeedsApproval {
                HStack {
                    Text("Stow waits for you to allow it in Login Items.").font(theme.font(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Login Items") { desktop.openLoginItemsSettings() }
                }
            }
            SettingsToggle(
                "Show in menu bar", identifier: "desktop.showsMenuBarItem",
                isOn: Binding(
                    get: { desktop.settings.showsMenuBarItem },
                    set: { shows in Task { await desktop.setShowsMenuBarItem(shows) } }))
            Text("New note, Show board, and the active profile’s recent notes.").font(theme.font(size: 11))
                .foregroundStyle(.secondary)
            HStack {
                Text("Quick note shortcut")
                Spacer()
                ShortcutRecorder(shortcut: desktop.settings.quickNoteShortcut) { shortcut in
                    Task { await desktop.setQuickNoteShortcut(shortcut) }
                }
                if desktop.settings.quickNoteShortcut != nil {
                    Button("Clear") { Task { await desktop.setQuickNoteShortcut(nil) } }
                }
            }.font(theme.font(size: 12))
            Text(
                "Opens a new note in its own window from any app."
                    + (showsEveryProfile ? " These settings apply to every profile." : "")
            )
            .font(theme.font(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem = desktop.problem {
                Text(problem).font(theme.font(size: 11)).foregroundStyle(.stowRed)
                    .fixedSize(horizontal: false, vertical: true)
                if problem.contains("Login Items") {
                    Button("Open Login Items") { desktop.openLoginItemsSettings() }
                }
            }
        }
        .onAppear { desktop.refreshLoginItem() }
    }
}

/// A button that records the next key pressed with Command, Option, or Control. Escape stops recording.
struct ShortcutRecorder: View {
    let shortcut: Shortcut?
    let onRecord: (Shortcut) -> Void
    @State private var isRecording = false
    @State private var needsModifier = false
    @State private var monitor: Any?

    var body: some View {
        Button(title) { isRecording ? stop() : start() }
            .accessibilityLabel("Quick note shortcut")
            .accessibilityValue(shortcut?.title ?? "None")
            .accessibilityHint(isRecording ? "Press the shortcut, or Escape to stop" : "Records a new shortcut")
            .accessibilityIdentifier("desktop.quickNoteShortcut")
            .onDisappear { stop() }
    }

    private var title: String {
        if isRecording { return needsModifier ? "Add ⌘, ⌥, or ⌃" : "Press a shortcut…" }
        return shortcut?.title ?? "Record shortcut"
    }

    private func start() {
        isRecording = true
        needsModifier = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stop()
            } else if let recorded = Self.shortcut(from: event) {
                stop()
                onRecord(recorded)
            } else {
                needsModifier = true
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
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
            kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        if let name = named[Int(event.keyCode)] { return name }
        return (event.charactersIgnoringModifiers ?? "").uppercased()
    }
}
