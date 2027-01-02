import AppKit

/// Shows a modal alert and says which button was chosen.
enum StowAlert {
    @MainActor static func noteTooLarge() {
        run("That doesn’t fit in one note", "A note holds up to 8 MiB of text.", buttons: ["OK"])
    }

    /// Runs the alert, in the warning style NSAlert uses by default, and returns the index of the chosen button in
    /// `buttons`. The first button is the default. Escape chooses Cancel, or the button at `escape`.
    @MainActor @discardableResult
    static func run(
        _ message: String, _ detail: String, buttons: [String], firstIsDestructive: Bool = false,
        escape: Int? = nil, accessory: NSView? = nil, appearance: NSAppearance? = nil
    ) -> Int {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        for title in buttons { alert.addButton(withTitle: title) }
        if firstIsDestructive { alert.buttons.first?.hasDestructiveAction = true }
        if let accessory {
            alert.accessoryView = accessory
            alert.window.initialFirstResponder = accessory
        }
        if let appearance { alert.window.appearance = appearance }
        let monitor = escape.flatMap { index in
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53, event.window === alert.window else { return event }
                alert.buttons[index].performClick(nil)
                return nil
            }
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}
