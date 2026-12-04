import Foundation

/// Values made once per key and kept, at most `limit` of them, safe to use from any thread. Full, it starts over.
final class BoundedCache<Key: Hashable, Value>: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var values: [Key: Value] = [:]

    init(limit: Int) { self.limit = limit }

    /// The value for `key`, made by `make` if there is none. Only finding and keeping it holds the lock.
    func value(for key: Key, make: () -> Value) -> Value {
        if let value = cached(key) { return value }
        let made = make()
        return lock.withLock {
            // Another thread may have kept one meanwhile.
            if let value = values[key] { return value }
            if values.count >= limit { values.removeAll() }
            values[key] = made
            return made
        }
    }

    /// The value kept for `key`, without making one.
    func cached(_ key: Key) -> Value? { lock.withLock { values[key] } }

    var count: Int { lock.withLock { values.count } }
}
