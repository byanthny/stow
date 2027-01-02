import Foundation

public enum AppearanceConfigError: LocalizedError, Equatable, Sendable {
    case tooLarge
    case tooManyMarks
    case invalidLine(Int, String)

    public var errorDescription: String? {
        switch self {
        case .tooLarge: "The config is larger than 1 MB."
        case .tooManyMarks: "The config has a character with too many accents."
        case .invalidLine(let line, let message): "Line \(line): \(message)"
        }
    }
}

/// Reads pasted configs and local files, including JSON, up to the size limit.
public enum ThemeConfigTransfer {
    public static let maximumBytes = 1_048_576

    public static func decode(_ data: Data) throws -> AppearanceSettings {
        guard data.count <= maximumBytes else {
            throw AppearanceError.invalidValue("config size (maximum 1 MB)")
        }
        guard let source = String(data: data, encoding: .utf8) else {
            throw AppearanceError.invalidValue("text encoding; use UTF-8")
        }
        try ConfigEntry.refuseLongMarks(source)
        if source.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
            return try AppearanceSettings.decodeTheme(data)
        }
        return try AppearanceSettings.decodeConfig(source)
    }

    public static func read(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // Read at most one byte beyond the limit, even if a file grows after the panel opens.
        do { return try PrivateFile.read(handle, maximumBytes: maximumBytes) } catch PrivateFileError.tooLarge {
            throw AppearanceError.invalidValue("file size (maximum 1 MB)")
        }
    }
}

extension AppearanceSettings {
    /// Applies partial overrides to a deterministic built-in preset, never the current app state.
    /// Values may be unquoted, or JSON strings when leading/trailing spaces or quotes must be preserved.
    public static func decodeConfig(_ text: String) throws -> AppearanceSettings {
        try AppearanceSettings(entries: ConfigEntry.parse(text, isKnown: ConfigEntry.isThemeKey))
    }

    init(entries: [ConfigEntry]) throws {
        var result = AppearanceSettings.default
        let moduleColors = entries.filter { ConfigEntry.modulePart(of: $0.key) != nil }
        if moduleColors.count > 400 {
            throw AppearanceConfigError.invalidLine(moduleColors[400].line, "A theme colors at most 200 modules.")
        }
        if let preset = entries.first(where: { $0.key == "preset" }) {
            guard let theme = ConfigEntry.presets.first(where: { $0.key == preset.value })?.settings else {
                throw AppearanceConfigError.invalidLine(preset.line, "Preset must be stow, graphite, or paper.")
            }
            result = theme
        }
        for entry in entries where entry.key != "preset" {
            if ["name", "font-family", "ui-font-family"].contains(entry.key), entry.value.utf8.count > Self.maximumNameBytes {
                throw AppearanceConfigError.invalidLine(entry.line, "‘\(entry.key)’ is too long.")
            }
            switch entry.key {
            case "name": result.name = entry.value
            case "color-scheme":
                guard let scheme = AppearanceColorScheme(rawValue: entry.value) else {
                    throw AppearanceConfigError.invalidLine(entry.line, "Color scheme must be dark or light.")
                }
                result.colorScheme = scheme
            case "font-family": result.editorFontName = entry.fontName
            case "font-size": result.editorFontSize = try entry.number()
            case "ui-font-family": result.interfaceFontName = entry.fontName
            case "ui-font-size": result.interfaceFontSize = try entry.number()
            case "line-height": result.editorLineHeight = try entry.number()
            case "background-opacity": result.backgroundOpacity = try entry.number()
            case "background": result.colors.background = entry.value
            case "surface": result.colors.surface = entry.value
            case "note": result.colors.note = entry.value
            case "text": result.colors.text = entry.value
            case "muted": result.colors.muted = entry.value
            case "amber": result.colors.amber = entry.value
            case "red": result.colors.red = entry.value
            case "green": result.colors.green = entry.value
            default:
                guard let (part, id) = ConfigEntry.modulePart(of: entry.key) else {
                    preconditionFailure("Config keys are checked before applying overrides")
                }
                result.moduleColors[id, default: ModuleColors()][keyPath: part] = entry.value
            }
            do { try result.validated() } catch {
                throw AppearanceConfigError.invalidLine(entry.line, error.localizedDescription)
            }
        }
        self = try result.validated()
    }

    /// Writes only the differences from the closest built-in preset, in a stable order.
    public func encodedConfig() throws -> String {
        try validated()
        var best: [String] = []
        for preset in ConfigEntry.presets {
            let lines = try configLines(preset: preset.key, base: preset.settings)
            if best.isEmpty || lines.count < best.count { best = lines }
        }
        return best.joined(separator: "\n") + "\n"
    }

    private func configLines(preset: String, base: AppearanceSettings) throws -> [String] {
        let original = try base.valuesByKey()
        return try ["preset = \(preset)"]
            + configValues().filter { original[$0.key] != $0.value }.map { "\($0.key) = \($0.value)" }
    }

    /// Every value as a config writes it, in order.
    private func configValues() throws -> [(key: String, value: String)] {
        let values = [
            ("name", try ConfigEntry.string(name)), ("color-scheme", colorScheme.rawValue),
            ("font-family", try editorFontName.map(ConfigEntry.string) ?? "system"),
            ("font-size", ConfigEntry.number(editorFontSize)),
            ("ui-font-family", try interfaceFontName.map(ConfigEntry.string) ?? "system"),
            ("ui-font-size", ConfigEntry.number(interfaceFontSize)),
            ("line-height", ConfigEntry.number(editorLineHeight)),
            ("background-opacity", ConfigEntry.number(backgroundOpacity)),
            ("background", colors.background), ("surface", colors.surface), ("note", colors.note),
            ("text", colors.text), ("muted", colors.muted), ("amber", colors.amber), ("red", colors.red),
            ("green", colors.green),
        ]
        let modules = moduleColors.sorted { $0.key < $1.key }.flatMap { id, chosen in
            [("panel.\(id)", chosen.panel), ("cards.\(id)", chosen.cards)].compactMap { key, color in
                color.map { (key, $0) }
            }
        }
        return (values + modules).map { (key: $0.0, value: $0.1) }
    }

    private func valuesByKey() throws -> [String: String] {
        Dictionary(try configValues().map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    /// How many values were set by hand, beyond the closest preset and not counting the name, and how many of them
    /// `other` replaces.
    public func ownValues(replacedBy other: AppearanceSettings) -> (replaced: Int, total: Int) {
        guard let values = try? valuesByKey(), let others = try? other.valuesByKey() else { return (0, 0) }
        let own = ConfigEntry.presets.compactMap { preset -> [String: String]? in
            guard let original = try? preset.settings.valuesByKey() else { return nil }
            return values.filter { $0.key != "name" && original[$0.key] != $0.value }
        }.min { $0.count < $1.count } ?? [:]
        return (own.filter { others[$0.key] != $0.value }.count, own.count)
    }
}
