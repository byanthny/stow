import AppKit
import Security
import StowCore
import SwiftUI

/// Secure notes' secrets in the login Keychain, one generic password per note and profile, never synced.
struct KeychainSecretStore: SecretStore {
    struct Failure: Error { let status: OSStatus }

    private static let service = "\(Bundle.main.bundleIdentifier ?? "Stow").secure-notes"
    /// The profile the secrets belong to, so a backup restored into another profile never shares one.
    let scope: String

    func secret(for id: UUID) throws -> String? {
        var query = query(id)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw Failure(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    func setSecret(_ secret: String, for id: UUID) throws {
        let data = Data(secret.utf8)
        let updated = SecItemUpdate(query(id) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw Failure(status: updated) }
        var item = query(id)
        item[kSecValueData] = data
        item[kSecAttrLabel] = "Stow secure note"
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure(status: added) }
    }

    func removeSecret(for id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }

    private func query(_ id: UUID) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service,
            kSecAttrAccount: "\(scope)/\(id.uuidString)", kSecAttrSynchronizable: false,
        ]
    }
}

enum SecretStores {
    private static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    /// Makes a profile's store: memory for hosted tests and testing-state runs, the Keychain otherwise.
    nonisolated(unsafe) static var make: @Sendable (_ scope: String) -> any SecretStore = { scope in
        isTesting ? InMemorySecretStore() : KeychainSecretStore(scope: scope)
    }
}

@MainActor
enum SecretClipboard {
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    static let copied = "Copied. The clipboard clears in a minute."
    /// The last secret copied, until it is cleared or something else is copied.
    private static var pending: (pasteboard: NSPasteboard, changeCount: Int, noteID: UUID?)?

    /// Copies a secret marked as concealed, on this Mac only, and clears it after `delay`.
    @discardableResult
    static func copy(
        _ secret: String, noteID: UUID? = nil, to pasteboard: NSPasteboard = .general,
        clearingAfter delay: Duration = .seconds(60)
    ) -> Task<Void, Never> {
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(secret, forType: .string)
        pasteboard.setData(Data(), forType: concealedType)
        let changeCount = pasteboard.changeCount
        pending = (pasteboard, changeCount, noteID)
        return Task { @MainActor in
            try? await Task.sleep(for: delay)
            // A secret copied since has its own minute.
            guard pending?.changeCount == changeCount else { return }
            clear(pasteboard: pasteboard)
        }
    }

    /// Clears a secret still on the clipboard: any, or only the one copied from `noteID`.
    static func clear(noteID: UUID? = nil, pasteboard: NSPasteboard? = nil) {
        guard let copied = pending, noteID == nil || copied.noteID == noteID,
            pasteboard == nil || copied.pasteboard === pasteboard
        else { return }
        pending = nil
        if copied.pasteboard.changeCount == copied.changeCount { copied.pasteboard.clearContents() }
    }

    /// Text that may become a note: none while the clipboard holds a concealed secret.
    static func pastableText(from pasteboard: NSPasteboard = .general) -> String? {
        guard pasteboard.types?.contains(concealedType) != true else { return nil }
        return pasteboard.string(forType: .string)
    }
}

/// New secure note…: a title, the secret, and when it expires.
enum SecureNotePrompt {
    struct Answer {
        var title: String
        var secret: String
        var expiry: SecureNoteExpiry
    }

    /// Asks for a title, a secret unless `asksSecret` is false (making an existing note secure), and the expiry. Asks
    /// again while `save` fails.
    @MainActor static func run(
        appearance: NSAppearance?, title initialTitle: String = "", asksSecret: Bool = true,
        save: (Answer) -> Bool
    ) {
        let rows: CGFloat = asksSecret ? 3 : 2
        let title = NSTextField(frame: NSRect(x: 0, y: (rows - 1) * 32, width: 260, height: 24))
        title.stringValue = initialTitle
        title.placeholderString = "Title, the only part shown on the board"
        title.setAccessibilityLabel("Title")
        title.setAccessibilityIdentifier("secureNote.title")
        let secret = NSSecureTextField(frame: NSRect(x: 0, y: 32, width: 260, height: 24))
        secret.placeholderString = "Text to keep hidden"
        secret.setAccessibilityLabel("Text to keep hidden")
        secret.setAccessibilityIdentifier("secureNote.secret")
        let expiry = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        expiry.addItems(withTitles: SecureNoteExpiry.allCases.map { "Expires: \($0.title)" })
        expiry.selectItem(at: SecureNoteExpiry.allCases.firstIndex(of: .never) ?? 0)
        expiry.setAccessibilityLabel("Expires")
        let fields = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: rows * 32 - 8))
        for view in asksSecret ? [title, secret, expiry] : [title, expiry] { fields.addSubview(view) }
        let explanation =
            asksSecret
            ? "A secure note hides its own text, such as a password or a code. The text is kept in your Keychain instead of the note’s file, backups, or exports, and shows only when you click it."
            : "The note’s text stays the same but is hidden: it moves to your Keychain with its link, its Markdown file is emptied, and it shows only when you click it. Backups made before now still hold the text."
        var problem: String?
        while true {
            let choice = StowAlert.run(
                asksSecret ? "New secure note" : "Make this note secure", problem ?? explanation,
                buttons: [asksSecret ? "Save" : "Make secure", "Cancel"], accessory: fields, appearance: appearance)
            guard choice == 0 else { return }
            if asksSecret, secret.stringValue.isEmpty {
                problem = "Enter the text to keep hidden."
                continue
            }
            let chosen = SecureNoteExpiry.allCases[max(0, expiry.indexOfSelectedItem)]
            let trimmed = title.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if save(Answer(title: trimmed, secret: secret.stringValue, expiry: chosen)) { return }
            problem = "The Keychain didn’t save the text. It may be locked. Try again, or cancel."
        }
    }
}

/// A secure note's body: its secret masked until shown, Copy, and when it expires.
struct SecureNoteBody: View {
    let store: AppStore
    let note: NoteModel
    @State private var shown: String?
    /// Why the last Show or Copy found no secret, so the Keychain is read only when asked.
    @State private var problem: SecretLookup?
    /// The Copy button says so for a moment.
    @State private var isCopied = false
    @Environment(\.stowTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The open note names itself, as a plain note's first line does.
            Label {
                Text(verbatim: note.boardTitle).font(theme.font(size: 13, weight: .semibold)).lineLimit(2)
                    .foregroundStyle(.stowText)
            } icon: {
                Image(systemName: "lock.fill").foregroundStyle(.stowMuted)
            }
            .accessibilityElement(children: .combine).accessibilityLabel("\(note.boardTitle), secure note")
            .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                Button(action: toggle) {
                    Text(verbatim: shown ?? "••••••••")
                        .font(.system(size: theme.settings.editorFontSize, design: .monospaced))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.stowText)
                .accessibilityLabel(shown == nil ? "Hidden text" : "Note text")
                .accessibilityValue(shown ?? "")
                .accessibilityHint(shown == nil ? "Shows the note's text" : "Hides the note's text")
                .help(shown == nil ? "The note's text, hidden. Click to show it." : "Click to hide the text again.")
                .accessibilityIdentifier("secureNote.reveal")
                Button(shown == nil ? "Show" : "Hide", action: toggle).controlSize(.small)
                Button(isCopied ? "Copied" : "Copy") {
                    let lookup = store.secret(of: note.id)
                    problem = lookup.secret == nil ? lookup : nil
                    guard let secret = lookup.secret else { return }
                    SecretClipboard.copy(secret, noteID: note.id)
                    isCopied = true
                    Announcement.post(SecretClipboard.copied)
                }
                .task(id: isCopied) {
                    guard isCopied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
                    isCopied = false
                }
                .controlSize(.small).accessibilityIdentifier("secureNote.copy")
                .help("Copies the note's text and clears it from the clipboard after a minute")
            }
            Group {
                if problem == .missing {
                    Text("This note’s text isn’t in this profile’s Keychain on this Mac.")
                } else if problem == .unavailable {
                    Text("The Keychain didn’t give the note’s text. It may be locked, or access was denied.")
                } else if let expiresAt = note.secure?.expiresAt {
                    MinuteAge(clock: store.clock) { _ in
                        Text("Expires \(expiresAt.formatted(.relative(presentation: .named)))")
                    }
                } else {
                    Text("Doesn’t expire")
                }
            }
            .font(theme.font(size: 10)).foregroundStyle(.stowMuted)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .onDisappear { shown = nil }
        .task(id: shown) {
            guard shown != nil, (try? await Task.sleep(for: .seconds(60))) != nil else { return }
            shown = nil
        }
        .onChange(of: store.isPaused) { shown = nil }
        // Hidden again once Stow isn't in front, as an always-on-top note can stay on screen.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            shown = nil
        }
    }

    private func toggle() {
        guard shown == nil else {
            shown = nil
            return
        }
        store.rememberOpened(note.id)
        let lookup = store.secret(of: note.id)
        shown = lookup.secret
        problem = lookup.secret == nil ? lookup : nil
    }
}
