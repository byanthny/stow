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
                        message("Not saved").help(error)
                            .accessibilityLabel("Not saved. \(error)")
                        Spacer(minLength: 0)
                        action
                    }.padding(.horizontal, 12).padding(.vertical, 5)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        message(error).fixedSize(horizontal: false, vertical: true)
                        action
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
            }
            .font(theme.font(size: 11))
            .accessibilityElement(children: .contain).accessibilityIdentifier("saveFailure")
        }
    }

    /// Its words keep the text color, which every note color leaves readable.
    private func message(_ text: String) -> some View {
        Label {
            Text(text).foregroundStyle(.stowText)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.stowAmber)
        }
    }

    @ViewBuilder private var action: some View {
        if store.needsNewerStow {
            EmptyView()
        } else if store.storageNeedsRecovery {
            Button("Recover saved data…", action: confirmRecovery).buttonStyle(.link)
        } else {
            Button("Retry saving") { Task { _ = await store.flush() } }.buttonStyle(.link)
        }
    }

    private func confirmRecovery() {
        let choice = StowAlert.run(
            "Back up saved data and start recovery?",
            "Stow keeps a backup of state.json and of any note files it can’t read. Then it opens the notes and settings it can read, or starts fresh, and adds the notes you’ve written since.",
            buttons: ["Cancel", "Back up and recover"], escape: 0)
        if choice == 1 { Task { await store.recoverState() } }
    }
}
