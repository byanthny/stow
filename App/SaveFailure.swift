import StowCore
import SwiftUI

/// Says that nothing is being saved, or that saved data needs recovery, and what to do. It stays in sight above a
/// window's notes, and takes one line in a note's own window.
struct SaveFailure: View {
    let store: AppStore
    var isCompact = false
    @Environment(\.stowTheme) private var theme

    var body: some View {
        if let error = store.saveError {
            Group {
                if isCompact {
                    HStack(spacing: 8) {
                        Label("Not saved", systemImage: "exclamationmark.triangle").help(error)
                            .accessibilityLabel("Not saved. \(error)")
                        Spacer(minLength: 0)
                        action
                    }.padding(.horizontal, 12).padding(.vertical, 5)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .fixedSize(horizontal: false, vertical: true)
                        action
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
            }
            .font(theme.font(size: 11)).foregroundStyle(.stowAmber)
            .accessibilityElement(children: .contain).accessibilityIdentifier("saveFailure")
        }
    }

    @ViewBuilder private var action: some View {
        if store.storageNeedsRecovery {
            Button("Recover saved data…", action: confirmRecovery).buttonStyle(.link)
        } else {
            Button("Retry saving") { Task { _ = await store.flush() } }.buttonStyle(.link)
        }
    }

    private func confirmRecovery() {
        let choice = StowAlert.run(
            "Back up saved data and start recovery?",
            "Stow keeps a backup of state.json and of any note files it can’t read. Then it opens the notes and settings it can read, or starts fresh, and adds the notes you’ve written since.",
            buttons: ["Back up and recover", "Cancel"])
        if choice == 0 { Task { await store.recoverState() } }
    }
}
