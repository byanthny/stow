import Foundation

/// One `key = value` line of a config.
struct ConfigEntry {
    let key: String
    let value: String
    let line: Int
    let quoted: Bool

    /// The lines that set something. Blank lines and lines that start with # are skipped.
    static func parse(_ text: String, isKnown: (String) -> Bool = { _ in true }) throws -> [ConfigEntry] {
        guard text.utf8.count <= ThemeConfigTransfer.maximumBytes else { throw AppearanceConfigError.tooLarge }
        try refuseLongMarks(text)
        var entries: [ConfigEntry] = []
        var seen: Set<String> = []
        let lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        for (offset, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let number = offset + 1
            guard let separator = line.firstIndex(of: "=") else {
                throw AppearanceConfigError.invalidLine(number, "Use key = value.")
            }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            guard isKnown(key) else {
                throw AppearanceConfigError.invalidLine(number, "Unknown setting ‘\(key.prefix(80))’.")
            }
            guard seen.insert(key).inserted else {
                throw AppearanceConfigError.invalidLine(number, "‘\(key)’ appears more than once.")
            }
            let rawValue = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            guard !rawValue.isEmpty else {
                throw AppearanceConfigError.invalidLine(number, "‘\(key)’ needs a value.")
            }
            let quoted = rawValue.hasPrefix("\"")
            let value: String
            if quoted {
                do { value = try JSONDecoder().decode(String.self, from: Data(rawValue.utf8)) } catch {
                    throw AppearanceConfigError.invalidLine(number, "Close the quotation marks, or leave them out.")
                }
            } else {
                value = rawValue
            }
            entries.append(ConfigEntry(key: key, value: value, line: number, quoted: quoted))
        }
        return entries
    }

    /// Comparing text sorts each character's combining marks, which takes minutes for a long run of them.
    static func refuseLongMarks(_ text: String) throws {
        var marks = 0
        for scalar in text.unicodeScalars {
            marks = scalar.properties.canonicalCombiningClass == .notReordered ? 0 : marks + 1
            guard marks <= 100 else { throw AppearanceConfigError.tooManyMarks }
        }
    }

    static func isThemeKey(_ key: String) -> Bool { themeKeys.contains(key) || modulePart(of: key) != nil }

    private static let themeKeys: Set<String> = [
        "preset", "name", "color-scheme", "font-family", "font-size", "ui-font-family", "ui-font-size",
        "line-height", "background-opacity", "background", "surface", "note", "text", "muted", "amber", "red", "green",
    ]
    static let presets: [(key: String, settings: AppearanceSettings)] = [
        ("stow", .default), ("graphite", .graphite), ("paper", .paper),
    ]

    /// The color that `panel.<module ID>` or `cards.<module ID>` sets, and the module's ID.
    static func modulePart(of key: String) -> (part: WritableKeyPath<ModuleColors, String?>, id: String)? {
        let pieces = key.split(separator: ".", maxSplits: 1).map(String.init)
        guard pieces.count == 2, ModuleColors.isValidID(pieces[1]) else { return nil }
        switch pieces[0] {
        case "panel": return (\.panel, pieces[1])
        case "cards": return (\.cards, pieces[1])
        default: return nil
        }
    }

    var fontName: String? { !quoted && value == "system" ? nil : value }

    func number() throws -> Double {
        guard let number = Double(value), number.isFinite else {
            throw AppearanceConfigError.invalidLine(line, "‘\(key)’ needs a number.")
        }
        return number
    }

    static func number(_ value: Double) -> String {
        Int(exactly: value).map { String($0) } ?? String(value)
    }

    static func string(_ value: String) throws -> String {
        guard
            value.hasPrefix("\"") || value == "system" || value.contains(where: \.isNewline)
                || value.trimmingCharacters(in: .whitespacesAndNewlines) != value
        else { return value }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
