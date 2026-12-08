import Foundation

/// The menu bar item and quick-note shortcut, for every profile on this Mac and never in a backup. Off until the
/// person turns them on.
public struct DesktopSettings: Codable, Equatable, Sendable {
    public var showsMenuBarItem = false
    /// Opens a new note from any app. Nil while none is set.
    public var quickNoteShortcut: Shortcut?

    public init() {}

    private enum CodingKeys: String, CodingKey { case showsMenuBarItem, quickNoteShortcut }

    /// A field that doesn't decode reads as off.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showsMenuBarItem = (try? container.decodeIfPresent(Bool.self, forKey: .showsMenuBarItem)) == true
        quickNoteShortcut = try? container.decodeIfPresent(Shortcut.self, forKey: .quickNoteShortcut)
    }
}

/// A key and its modifiers. It needs Command, Option, or Control, so it never takes a plain key from other apps.
public struct Shortcut: Codable, Equatable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let control = Modifiers(rawValue: 1 << 2)
        public static let shift = Modifiers(rawValue: 1 << 3)
        static let all: Modifiers = [.command, .option, .control, .shift]
    }

    /// The key's virtual key code, as macOS numbers keys.
    public let keyCode: UInt16
    public let modifiers: Modifiers
    /// The key's label, such as N or Space.
    public let key: String

    public init?(keyCode: UInt16, modifiers: Modifiers, key: String) {
        guard keyCode < 128, modifiers.isSubset(of: .all), !modifiers.isDisjoint(with: [.command, .option, .control]),
            (1...12).contains(key.count),
            !key.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
        else { return nil }
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// Modifiers in the order menus show them, then the key, such as ⌥⌘N.
    public var title: String {
        let symbols: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + key
    }

    private enum CodingKeys: String, CodingKey { case keyCode, modifiers, key }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let keyCode = try container.decode(UInt16.self, forKey: .keyCode)
        let modifiers = Modifiers(rawValue: try container.decode(Int.self, forKey: .modifiers))
        guard
            let shortcut = Shortcut(
                keyCode: keyCode, modifiers: modifiers, key: try container.decode(String.self, forKey: .key))
        else { throw DecodingError.dataCorruptedError(forKey: .key, in: container, debugDescription: "Not a shortcut") }
        self = shortcut
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(keyCode, forKey: .keyCode)
        try container.encode(modifiers.rawValue, forKey: .modifiers)
        try container.encode(key, forKey: .key)
    }
}
