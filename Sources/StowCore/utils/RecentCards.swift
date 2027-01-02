import StowExtensionSDK
import os

/// The cards last turned into JSON or read from it, so that drawing cards that haven't changed does neither again.
/// Comparing is quick, since a hit shares its storage with what was kept.
enum RecentCards {
    private typealias Entry = (cards: [PullRequestSnapshot], data: JSONValue)
    /// Enough for a few open profiles, each with cards it saves and cards it only holds in memory.
    private static let capacity = 6
    private static let entries = OSAllocatedUnfairLock<[Entry]>(initialState: [])

    static func data(of cards: [PullRequestSnapshot]) -> JSONValue? {
        entries.withLock { $0 }.first { $0.cards == cards }?.data
    }

    static func cards(in data: JSONValue) -> [PullRequestSnapshot]? {
        entries.withLock { $0 }.first { $0.data == data }?.cards
    }

    static func remember(_ cards: [PullRequestSnapshot], as data: JSONValue) {
        guard !cards.isEmpty else { return }
        entries.withLock { entries in
            entries.insert((cards, data), at: 0)
            if entries.count > capacity { entries.removeLast() }
        }
    }
}
