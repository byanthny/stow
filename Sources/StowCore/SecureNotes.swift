import Foundation

/// What a secure note saves: its title and when it expires. Its secret lives only in a `SecretStore`.
public struct SecureNote: Codable, Equatable, Sendable {
    public static let maximumTitleLength = 200
    public var title: String
    /// Nil never expires.
    public var expiresAt: Date?

    public init(title: String, expiresAt: Date? = nil) {
        self.title = String(title.prefix(Self.maximumTitleLength))
        self.expiresAt = expiresAt
    }

    public func isExpired(at date: Date) -> Bool { expiresAt.map { $0 <= date } ?? false }
}

/// How long a new secure note lasts.
public enum SecureNoteExpiry: String, CaseIterable, Sendable {
    case hour, day, week, never

    public var title: String {
        switch self {
        case .hour: "In an hour"
        case .day: "In a day"
        case .week: "In a week"
        case .never: "Never"
        }
    }

    /// When a note made at `date` expires, or nil for never.
    public func expiry(from date: Date) -> Date? {
        switch self {
        case .hour: date.addingTimeInterval(60 * 60)
        case .day: date.addingTimeInterval(24 * 60 * 60)
        case .week: date.addingTimeInterval(7 * 24 * 60 * 60)
        case .never: nil
        }
    }
}

/// Where secure notes' secrets live, by note ID: the Keychain in the app, memory in tests and demo runs.
public protocol SecretStore: Sendable {
    func secret(for id: UUID) throws -> String?
    func setSecret(_ secret: String, for id: UUID) throws
    /// Removing a secret that isn't there succeeds.
    func removeSecret(for id: UUID) throws
}

/// Secrets kept in memory only, gone when the process ends.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var secrets: [UUID: String] = [:]

    public init() {}

    public func secret(for id: UUID) throws -> String? { lock.withLock { secrets[id] } }
    public func setSecret(_ secret: String, for id: UUID) throws { lock.withLock { secrets[id] = secret } }
    public func removeSecret(for id: UUID) throws { lock.withLock { secrets[id] = nil } }
    public var ids: Set<UUID> { lock.withLock { Set(secrets.keys) } }
}

extension Note {
    public var isSecure: Bool { secure != nil }

    /// A title to offer when making this note secure: only a heading on its first line with more text below it, so
    /// a first line that is itself the secret never becomes a title.
    public var secureTitleSuggestion: String {
        let lines = markdown.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count > 1 else { return "" }
        let marks = lines[0].prefix { $0 == "#" }
        let rest = lines[0].dropFirst(marks.count)
        guard (1...6).contains(marks.count), rest.first == " " || rest.first == "\t" else { return "" }
        return rest.trimmingCharacters(in: .whitespaces)
    }
}
