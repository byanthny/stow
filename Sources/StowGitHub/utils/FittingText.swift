import Foundation

extension String {
    /// The text cut after its last character that fits in `limit` UTF-8 bytes.
    func fitting(utf8 limit: Int) -> String {
        guard utf8.count > limit else { return self }
        var end = startIndex
        var used = 0
        while end < endIndex {
            let next = index(after: end)
            used += self[end..<next].utf8.count
            if used > limit { break }
            end = next
        }
        return String(self[..<end])
    }
}
