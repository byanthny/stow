import Foundation

/// Return in a Markdown list, outside fenced code: the next bullet, number, or task-list item, or the list's end.
public enum MarkdownList {
    /// What Return at `location` does, or nil to break the line as usual. Only an empty item under another ends a list.
    public static func returnAction(in source: String, at location: Int) -> Checklist.Return? {
        let text = source as NSString
        guard location <= text.length else { return nil }
        let line = line(in: text, at: location)
        if let item = Checklist.item(in: source, at: location) {
            let action = Checklist.returnAction(in: source, at: location)
            guard case .end = action, !followsItem(line, in: text) else { return action }
            return .insert(Checklist.nextItem(after: item, in: text))
        }
        guard let match = itemPattern.firstMatch(in: source, range: line),
            breakPattern.firstMatch(in: source, range: line) == nil
        else { return nil }
        let textStart = NSMaxRange(match.range)
        guard location >= textStart else { return nil }
        let blocks = MarkdownCode.spans(in: source).filter { $0.kind == .block }.map(\.range)
        guard !blocks.contains(where: { NSIntersectionRange($0, line).length > 0 }) else { return nil }
        let rest = NSRange(location: textStart, length: NSMaxRange(line) - textStart)
        if text.substring(with: rest).allSatisfy(\.isWhitespace), followsItem(line, in: text) {
            return .end(NSRange(location: line.location, length: textStart - line.location))
        }
        let indent = text.substring(with: match.range(at: 1))
        let marker = Checklist.nextMarker(text.substring(with: match.range(at: 2)))
        return .insert("\n" + indent + marker + text.substring(with: match.range(at: 3)))
    }

    /// Whether the line above `line` is a list item.
    private static func followsItem(_ line: NSRange, in text: NSString) -> Bool {
        guard line.location > 0 else { return false }
        let above = self.line(in: text, at: line.location - 1)
        return itemPattern.firstMatch(in: text as String, range: above) != nil
            && breakPattern.firstMatch(in: text as String, range: above) == nil
    }

    /// The line holding `location`, without its break.
    private static func line(in text: NSString, at location: Int) -> NSRange {
        var line = text.lineRange(for: NSRange(location: location, length: 0))
        var end = NSMaxRange(line)
        while end > line.location, [0x0A, 0x0D].contains(text.character(at: end - 1)) { end -= 1 }
        line.length = end - line.location
        return line
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants, covered by the tests.
        try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    }

    /// Indent, marker, and the spacing before the item's text.
    private static let itemPattern = regex(#"^([ \t]*)([-*+•]|\d{1,9}[.)])([ \t]+)"#)
    /// A thematic break such as `- - -`, which isn't a list.
    private static let breakPattern = regex(#"^[ \t]*([-*_])(?:[ \t]*\1){2,}[ \t]*$"#)
}
