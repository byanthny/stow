import Foundation

/// Task-list items in a note's Markdown, such as `- [ ] Buy milk`, outside fenced code. Ranges are UTF-16 offsets.
public enum Checklist {
    public struct Item: Equatable, Sendable {
        /// The line without its break.
        public var line: NSRange
        /// The indentation, list marker, and spacing before the box.
        public var lead: NSRange
        public var marker: NSRange
        /// `[ ]` or `[x]`.
        public var box: NSRange
        public var isChecked: Bool
        /// Where the item's text starts, after the box and one space.
        public var textStart: Int
        public var isEmpty: Bool
    }

    /// A change to a note's text, with the selection to show after it.
    public struct Edit: Equatable, Sendable {
        public var range: NSRange
        public var replacement: String
        public var selection: NSRange
    }

    /// What Return does on an item.
    public enum Return: Equatable, Sendable {
        /// Inserts this text, which starts a new item.
        case insert(String)
        /// Removes the empty item's marker and box, ending the list.
        case end(NSRange)
    }

    public static func items(in source: String) -> [Item] {
        let text = source as NSString
        let blocks = MarkdownCode.spans(in: source).filter { $0.kind == .block }.map(\.range)
        var items: [Item] = []
        text.enumerateSubstrings(
            in: NSRange(location: 0, length: text.length), options: [.byLines, .substringNotRequired]
        ) { _, line, _, _ in
            guard !isInside(line, blocks), let item = item(in: text, line: line)
            else { return }
            items.append(item)
        }
        return items
    }

    /// Ticked and total items, or nil when the note has none.
    public static func progress(in source: String) -> (done: Int, total: Int)? {
        let items = items(in: source)
        return items.isEmpty ? nil : (items.filter(\.isChecked).count, items.count)
    }

    /// What Return at `location` does, or nil when it should break the line as usual.
    public static func returnAction(in source: String, at location: Int) -> Return? {
        let text = source as NSString
        guard let item = item(in: source, at: location), location >= item.textStart else { return nil }
        if item.isEmpty {
            return .end(NSRange(location: item.lead.location, length: item.textStart - item.lead.location))
        }
        return .insert(nextItem(after: item, in: text))
    }

    /// A line break and the empty item that follows `item`.
    static func nextItem(after item: Item, in text: NSString) -> String {
        let indent = text.substring(
            with: NSRange(location: item.line.location, length: item.marker.location - item.line.location))
        let spacingStart = NSMaxRange(item.marker)
        let spacing = text.substring(with: NSRange(location: spacingStart, length: item.box.location - spacingStart))
        return "\n" + indent + nextMarker(text.substring(with: item.marker)) + spacing + "[ ] "
    }

    /// The item on the line holding `location`, or nil.
    public static func item(in source: String, at location: Int) -> Item? {
        let text = source as NSString
        guard location <= text.length else { return nil }
        var line = text.lineRange(for: NSRange(location: location, length: 0))
        var end = NSMaxRange(line)
        while end > line.location, [0x0A, 0x0D].contains(text.character(at: end - 1)) { end -= 1 }
        line.length = end - line.location
        guard let item = item(in: text, line: line) else { return nil }
        let blocks = MarkdownCode.spans(in: source).filter { $0.kind == .block }.map(\.range)
        return isInside(line, blocks) ? nil : item
    }

    /// Turns the lines `selection` touches into items, or back into list lines when all of them are items.
    public static func toggledLines(in source: String, selection: NSRange) -> Edit? {
        let text = source as NSString
        let lines = lineRanges(in: text, touching: selection)
        let blocks = MarkdownCode.spans(in: source).filter { $0.kind == .block }.map(\.range)
        let editable = lines.filter { !isInside($0, blocks) }
        guard !editable.isEmpty else { return nil }
        let written = editable.filter { !text.substring(with: $0).allSatisfy(\.isWhitespace) }
        let targets = written.isEmpty ? [editable[0]] : written
        let removes = targets.allSatisfy { item(in: text, line: $0) != nil }
        var edits: [(NSRange, String)] = []
        for line in targets {
            if removes, let item = item(in: text, line: line) {
                edits.append((NSRange(location: item.box.location, length: item.textStart - item.box.location), ""))
            } else if !removes, item(in: text, line: line) == nil {
                if let list = listPattern.firstMatch(in: source, range: line) {
                    edits.append((NSRange(location: NSMaxRange(list.range), length: 0), "[ ] "))
                } else {
                    let indent = indentPattern.firstMatch(in: source, range: line)?.range.length ?? 0
                    edits.append((NSRange(location: line.location + indent, length: 0), "- [ ] "))
                }
            }
        }
        return apply(edits, to: text, selection: selection)
    }

    /// Ticks every item `selection` touches, or clears them all when all are ticked.
    public static func toggledChecks(in source: String, selection: NSRange) -> Edit? {
        let text = source as NSString
        let lines = lineRanges(in: text, touching: selection)
        let touched = items(in: source).filter { item in lines.contains { NSEqualRanges($0, item.line) } }
        guard !touched.isEmpty else { return nil }
        let checks = touched.contains { !$0.isChecked }
        return apply(touched.map { ($0.box, checks ? "[x]" : "[ ]") }, to: text, selection: selection)
    }

    /// The box's text after a click.
    public static func toggledBox(_ item: Item) -> String { item.isChecked ? "[ ]" : "[x]" }

    /// Typing `]` to close a box at a line's start writes `- [ ] ` with its space; a space after that is dropped.
    public static func typingEdit(in source: String, at location: Int, typing typed: String) -> Edit? {
        let text = source as NSString
        guard typed == "]" || typed == " ", location <= text.length else { return nil }
        let lineStart = text.lineRange(for: NSRange(location: location, length: 0)).location
        let before = NSRange(location: lineStart, length: location - lineStart)
        var lineEnd = location
        while lineEnd < text.length, ![0x0A, 0x0D].contains(text.character(at: lineEnd)) { lineEnd += 1 }
        let edit: Edit
        if typed == " " {
            guard lineEnd == location, spaceAfterBoxPattern.firstMatch(in: source, range: before) != nil
            else { return nil }
            let caret = NSRange(location: location, length: 0)
            edit = Edit(range: caret, replacement: "", selection: caret)
        } else {
            let line = (text.substring(with: before) + "]") as NSString
            guard let match = closedBoxPattern.firstMatch(
                in: line as String, range: NSRange(location: 0, length: line.length))
            else { return nil }
            func part(_ index: Int, or fallback: String) -> String {
                match.range(at: index).location == NSNotFound ? fallback : line.substring(with: match.range(at: index))
            }
            let spaced = lineEnd > location && [0x20, 0x09].contains(text.character(at: location))
            let replacement = part(1, or: "") + part(2, or: "-") + " [" + part(3, or: " ") + "]" + (spaced ? "" : " ")
            let end = lineStart + (replacement as NSString).length
            edit = Edit(range: before, replacement: replacement, selection: NSRange(location: end, length: 0))
        }
        let lineRange = NSRange(location: lineStart, length: lineEnd - lineStart)
        let blocks = MarkdownCode.spans(in: source).filter { $0.kind == .block }.map(\.range)
        return isInside(lineRange, blocks) ? nil : edit
    }

    /// One item on `line`, or nil.
    static func item(in text: NSString, line: NSRange) -> Item? {
        guard let match = taskPattern.firstMatch(in: text as String, range: line) else { return nil }
        let box = match.range(at: 4)
        let textStart = match.range(at: 5).location == NSNotFound ? NSMaxRange(box) : NSMaxRange(match.range(at: 5))
        let rest = NSRange(location: textStart, length: NSMaxRange(line) - textStart)
        return Item(
            line: line, lead: NSRange(location: line.location, length: box.location - line.location),
            marker: match.range(at: 2), box: box, isChecked: text.character(at: box.location + 1) != 0x20,
            textStart: textStart, isEmpty: text.substring(with: rest).allSatisfy(\.isWhitespace))
    }

    /// Whether `line` lies in a fenced block, an empty line included.
    private static func isInside(_ line: NSRange, _ blocks: [NSRange]) -> Bool {
        blocks.contains { NSIntersectionRange($0, line).length > 0 || NSLocationInRange(line.location, $0) }
    }

    /// `-` stays `-`; `3.` becomes `4.`.
    static func nextMarker(_ marker: String) -> String {
        guard let delimiter = marker.last, let number = Int(marker.dropLast()), delimiter == "." || delimiter == ")"
        else { return marker }
        return "\(number + 1)\(delimiter)"
    }

    /// Lines without their breaks, from the line holding the selection's start to the one holding its end.
    private static func lineRanges(in text: NSString, touching selection: NSRange) -> [NSRange] {
        var lines: [NSRange] = []
        let covered = text.lineRange(for: selection)
        text.enumerateSubstrings(in: covered, options: [.byLines, .substringNotRequired]) { _, line, _, _ in
            lines.append(line)
        }
        // A caret after a final line break sits on an empty last line.
        if lines.isEmpty || (selection.location == text.length && covered.location == text.length) {
            lines = [NSRange(location: selection.location, length: 0)]
        }
        return lines
    }

    /// One replacement covering `edits`, which are apart and in order, keeping the selection on the same text.
    private static func apply(_ edits: [(NSRange, String)], to text: NSString, selection: NSRange) -> Edit? {
        guard let first = edits.first, let last = edits.last else { return nil }
        var replacement = ""
        var cursor = first.0.location
        for (range, string) in edits {
            replacement += text.substring(with: NSRange(location: cursor, length: range.location - cursor)) + string
            cursor = NSMaxRange(range)
        }
        func mapped(_ location: Int) -> Int {
            var offset = 0
            for (range, string) in edits {
                let length = (string as NSString).length
                if NSMaxRange(range) <= location {
                    offset += length - range.length
                } else if range.location < location {
                    return range.location + offset + length
                } else {
                    break
                }
            }
            return location + offset
        }
        let start = mapped(selection.location)
        return Edit(
            range: NSRange(location: first.0.location, length: NSMaxRange(last.0) - first.0.location),
            replacement: replacement, selection: NSRange(location: start, length: mapped(NSMaxRange(selection)) - start)
        )
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants, covered by the tests.
        try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    }

    /// Indent, marker, spacing, box, and the one space after it.
    static let taskPattern = regex(#"^([ \t]*)([-*+]|\d{1,9}[.)])([ \t]+)(\[[ xX]\])(?:([ \t])|$)"#)
    private static let listPattern = regex(#"^[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]+"#)
    private static let indentPattern = regex(#"^[ \t]*"#)
    /// Indent, an optional marker, and a box being closed, such as `[]`, `-[ ]`, or `1. [x]`.
    private static let closedBoxPattern = regex(#"^([ \t]*)(?:([-*+]|\d{1,9}[.)])[ \t]*)?\[([ xX])?\]$"#)
    /// An item's box and the one space after it, with nothing typed after them yet.
    private static let spaceAfterBoxPattern = regex(#"^[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]+\[[ xX]\] $"#)
}
