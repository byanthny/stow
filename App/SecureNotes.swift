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
    /// The last secret copied, until it is cleared or something else is copied.
    private static var pending: (pasteboard: NSPasteboard, changeCount: Int, noteID: UUID?)?

    /// Copies a secret marked as concealed, so clipboard managers skip it, for this Mac only, and clears it after
    /// `delay` unless something else was copied since.
    @discardableResult
    static func copy(
        _ secret: String, noteID: UUID? = nil, to pasteboard: NSPasteboard = .general,
        clearingAfter delay: Duration = .seconds(60)
    ) -> Task<Void, Never> {
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(secret, forType: .string)
        pasteboard.setData(Data(), forType: concealedType)
        pending = (pasteboard, pasteboard.changeCount, noteID)
        return Task { @MainActor in
            try? await Task.sleep(for: delay)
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

    /// Asks for a title, a secret unless `asksSecret` is false (making an existing note secure), and the expiry.
    @MainActor static func run(appearance: NSAppearance?, title initialTitle: String = "", asksSecret: Bool = true)
        -> Answer?
    {
        let rows: CGFloat = asksSecret ? 3 : 2
        let title = NSTextField(frame: NSRect(x: 0, y: (rows - 1) * 32, width: 260, height: 24))
        title.stringValue = initialTitle
        title.placeholderString = "Title, shown on the board"
        title.setAccessibilityLabel("Title")
        title.setAccessibilityIdentifier("secureNote.title")
        let secret = NSSecureTextField(frame: NSRect(x: 0, y: 32, width: 260, height: 24))
        secret.placeholderString = "Secret"
        secret.setAccessibilityLabel("Secret")
        secret.setAccessibilityIdentifier("secureNote.secret")
        let expiry = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        expiry.addItems(withTitles: SecureNoteExpiry.allCases.map { "Expires: \($0.title)" })
        expiry.selectItem(at: SecureNoteExpiry.allCases.firstIndex(of: .never) ?? 0)
        expiry.setAccessibilityLabel("Expires")
        let fields = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: rows * 32 - 8))
        for view in asksSecret ? [title, secret, expiry] : [title, expiry] { fields.addSubview(view) }
        let explanation =
            asksSecret
            ? "The secret is kept in your Keychain, never in the note’s file, backups, or exports."
            : "Its text moves to your Keychain and its Markdown file is emptied. Backups made before now still hold the text."
        var problem: String?
        while true {
            let choice = StowAlert.run(
                asksSecret ? "New secure note" : "Make this note secure", problem ?? explanation,
                buttons: [asksSecret ? "Save" : "Make secure", "Cancel"], accessory: fields, appearance: appearance)
            guard choice == 0 else { return nil }
            if asksSecret, secret.stringValue.isEmpty {
                problem = "Enter the secret to keep."
                continue
            }
            let chosen = SecureNoteExpiry.allCases[max(0, expiry.indexOfSelectedItem)]
            let trimmed = title.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return Answer(title: trimmed, secret: secret.stringValue, expiry: chosen)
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
    @Environment(\.stowTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "lock").foregroundStyle(.stowMuted).accessibilityHidden(true)
                Button(action: toggle) {
                    Text(verbatim: shown ?? "••••••••").font(.system(size: 12, design: .monospaced)).lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.stowText)
                .accessibilityLabel(shown == nil ? "Hidden secret" : "Secret")
                .accessibilityValue(shown ?? "")
                .accessibilityHint(shown == nil ? "Shows the secret" : "Hides the secret")
                .accessibilityIdentifier("secureNote.reveal")
                Button(shown == nil ? "Show" : "Hide", action: toggle).controlSize(.small)
                Button("Copy") {
                    let lookup = store.secret(of: note.id)
                    problem = lookup.secret == nil ? lookup : nil
                    if let secret = lookup.secret { SecretClipboard.copy(secret, noteID: note.id) }
                }
                .controlSize(.small).accessibilityIdentifier("secureNote.copy")
                .help("Copies the secret and clears it from the clipboard after a minute")
            }
            Group {
                if problem == .missing {
                    Text("This secret isn’t in this profile’s Keychain on this Mac.")
                } else if problem == .unavailable {
                    Text("The Keychain didn’t give the secret. It may be locked, or access was denied.")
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
        let lookup = store.secret(of: note.id)
        shown = lookup.secret
        problem = lookup.secret == nil ? lookup : nil
    }
}
