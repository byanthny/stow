import Foundation

extension Date {
    /// A steady, short age like "2m ago", or "just now" in the first minute, for labels that update each minute.
    public func shortAge(relativeTo now: Date = .now, locale: Locale = .current) -> String {
        guard now.timeIntervalSince(self) >= 60 else { return "just now" }
        return ShortAge.formatters.value(for: locale) { LockedFormatter(ShortAge.formatter(locale)) }
            .string(for: self, relativeTo: now)
    }
}

enum ShortAge {
    /// One formatter per locale, each with its own lock.
    static let formatters = BoundedCache<Locale, LockedFormatter>(limit: 8)

    static func formatter(_ locale: Locale) -> RelativeDateTimeFormatter {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.locale = locale
        return formatter
    }
}

/// A formatter one thread uses at a time.
final class LockedFormatter: @unchecked Sendable {
    private let lock = NSLock()
    private let formatter: RelativeDateTimeFormatter

    init(_ formatter: RelativeDateTimeFormatter) { self.formatter = formatter }

    var locale: Locale { lock.withLock { formatter.locale } }

    func string(for date: Date, relativeTo now: Date) -> String {
        lock.withLock { formatter.localizedString(for: date, relativeTo: now) }
    }
}
