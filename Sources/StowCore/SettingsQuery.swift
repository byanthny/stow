import Foundation

/// What someone typed to find a setting. Its words match in any order, ignoring case and diacritics.
public struct SettingsQuery: Equatable, Sendable {
    private let words: [String]

    public init(_ text: String) {
        words = Self.folded(text).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Nothing is typed, so everything matches.
    public var isEmpty: Bool { words.isEmpty }

    /// Whether every word appears somewhere in a setting's texts: its title, hint, keywords, page and group.
    public func matches(_ texts: [String]) -> Bool {
        guard !isEmpty else { return true }
        let texts = texts.map(Self.folded)
        return words.allSatisfy { word in texts.contains { $0.contains(word) } }
    }

    /// Settings use curly apostrophes, while keyboards type straight ones.
    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "’", with: "'")
    }
}
