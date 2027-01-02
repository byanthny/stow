import Foundation
import StowExtensionSDK

/// The settings of a profile and of this Mac that can be shared as text. It holds no notes, pull requests, account
/// details or file locations, and nothing in it turns on GitHub, a module, an accessory or an update check.
public struct SettingsConfig: Equatable, Sendable {
    /// The settings for every profile on this Mac.
    public struct Mac: Equatable, Sendable {
        public var showsMenuBarItem = false
        public var quickNoteShortcut: ShortcutName?
        public var alwaysShowsProfileName = false
        public init() {}
    }

    /// Nil leaves these out, as the demo does.
    public var mac: Mac?
    public var appearance = AppearanceSettings.default
    public var boardLayout = BoardLayout()
    public var showsChecklists = true
    public var secureNotesEnabled = false
    public var hidesNotePreviews = false
    public var hidesWhenSwitchingAway = true
    public var hideKeepsAlwaysOnTopNotes = false
    public var terminalCardKeepTime = TerminalCardKeepTime.default
    public var keepsOnlySelectedOwners = false
    public var modules: [Module] = []

    /// A module's settings and what they're set to.
    public struct Module: Equatable, Sendable {
        public var id: String
        public var name: String
        public var settings: [ModuleSettingSpec]
        /// By setting ID.
        public var values: [String: JSONValue]

        public init(id: String, name: String, settings: [ModuleSettingSpec], values: [String: JSONValue] = [:]) {
            self.id = id
            self.name = name
            self.settings = settings
            self.values = values
        }
    }

    public init() {}

    public init(_ state: AppState) {
        appearance = state.appearance
        boardLayout = state.boardLayout
        showsChecklists = state.showsChecklists
        secureNotesEnabled = state.secureNotesEnabled
        hidesNotePreviews = state.hidesNotePreviews
        hidesWhenSwitchingAway = state.hidesWhenSwitchingAway
        hideKeepsAlwaysOnTopNotes = state.hideKeepsAlwaysOnTopNotes
        terminalCardKeepTime = state.terminalCardKeepTime
        keepsOnlySelectedOwners = state.keepsOnlySelectedOwners
    }
}

/// A shortcut as people write it, such as option+command+N. Which key has that label depends on the keyboard.
public struct ShortcutName: Equatable, Sendable {
    public var modifiers: Shortcut.Modifiers
    public var key: String

    public init(_ shortcut: Shortcut) {
        modifiers = shortcut.modifiers
        key = shortcut.key
    }

    public init?(_ text: String) {
        modifiers = []
        var rest = Substring(text)
        while let (name, modifier) = Self.names.first(where: { rest.lowercased().hasPrefix($0.0 + "+") }) {
            modifiers.insert(modifier)
            rest = rest.dropFirst(name.count + 1)
        }
        key = rest.count == 1 ? rest.uppercased() : String(rest)
        guard Shortcut(keyCode: 0, modifiers: modifiers, key: key) != nil else { return nil }
    }

    public var text: String {
        (Self.names.filter { modifiers.contains($0.1) }.map(\.0) + [key]).joined(separator: "+")
    }

    private static let names: [(String, Shortcut.Modifiers)] = [
        ("control", .control), ("option", .option), ("shift", .shift), ("command", .command),
    ]
}

// MARK: Text

extension SettingsConfig {
    /// Every setting under its page, each with what it accepts and its default.
    public func encoded() throws -> String {
        let defaults = defaults
        var lines = [
            "# Stow settings. A setting that isn't here stays as it is.",
            "# Turning on GitHub, modules, update checks, and opening at login is left to you.",
        ]
        for (title, settings) in Self.sections(for: self) {
            let shown = settings.compactMap { setting in setting.get(self).map { (setting, $0) } }
            guard !shown.isEmpty else { continue }
            lines += ["", "# \(title)"]
            for (setting, value) in shown {
                lines += [
                    "",
                    "# \(setting.title): \(setting.accepts). Default: \(setting.get(defaults) ?? "none").",
                    "\(setting.key) = \(value)",
                ]
            }
        }
        lines += ["", "# Theme", "", "# What a theme leaves out comes from its preset: stow, graphite, or paper."]
        return lines.joined(separator: "\n") + "\n" + (try appearance.encodedConfig())
    }

    /// Takes the settings in `text`. Any theme setting in it replaces the whole theme, as a theme config does. A
    /// mistake changes nothing. Returns the settings that aren't in this Stow, which change nothing either.
    @discardableResult
    public mutating func apply(_ text: String) throws -> [String] {
        var result = self
        let settings = Dictionary(
            Self.sections(for: self).flatMap(\.settings).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var theme: [ConfigEntry] = []
        var missing: [String] = []
        for entry in try ConfigEntry.parse(text) {
            if let setting = settings[entry.key] {
                guard setting.set(&result, entry.value) else {
                    throw AppearanceConfigError.invalidLine(
                        entry.line, "‘\(entry.key)’ takes \(setting.accepts), not ‘\(entry.value.prefix(80))’.")
                }
            } else if ConfigEntry.isThemeKey(entry.key) {
                theme.append(entry)
            } else {
                missing.append(entry.key)
            }
        }
        if !theme.isEmpty { result.appearance = try AppearanceSettings(entries: theme) }
        self = result
        return missing
    }

    /// The settings that differ from `other`'s, each with its new value.
    public func changes(from other: SettingsConfig) -> [String] {
        let names = Set(modules.map(\.name))
        var changes: [String] = []
        for (title, settings) in Self.sections(for: self) {
            let prefix = names.contains(title) ? "\(title) → " : ""
            for setting in settings {
                guard let value = setting.get(self), value != setting.get(other) else { continue }
                let shown = setting.accepts == Self.onOff ? (value == "true" ? "on" : "off") : value
                changes.append("\(prefix)\(setting.title): \(shown)")
            }
        }
        if appearance != other.appearance { changes.append("Theme") }
        return changes
    }

    /// The privacy settings that are on in `other` and off here. A restore keeps them on.
    public func privacyTurnedOff(from other: SettingsConfig) -> [String] {
        let keys = ["hide-note-previews", "keep-only-selected-organizations"]
        let settings = Self.sections(for: self).flatMap(\.settings).filter { keys.contains($0.key) }
        return settings.filter { $0.get(other) == "true" && $0.get(self) == "false" }.map(\.title)
    }

    private static let modulePrefix = "module."

    /// The same modules with nothing set.
    private var defaults: SettingsConfig {
        var defaults = SettingsConfig()
        defaults.mac = Mac()
        defaults.modules = modules.map { Module(id: $0.id, name: $0.name, settings: $0.settings) }
        return defaults
    }

    /// One setting as a line of text.
    private struct Setting {
        let key: String
        let title: String
        let accepts: String
        /// Nil leaves the setting out.
        let get: (SettingsConfig) -> String?
        /// False when the value isn't one the setting accepts.
        let set: (inout SettingsConfig, String) -> Bool
    }

    private static func sections(for config: SettingsConfig) -> [(title: String, settings: [Setting])] {
        let mac = [
            macSetting("menu-bar-item", "Show in menu bar", onOff, \.showsMenuBarItem, text: { "\($0)" }, Bool.init),
            macSetting(
                "quick-note-shortcut", "Quick note shortcut", "keys such as option+command+N, or none",
                \.quickNoteShortcut, text: { $0?.text ?? "none" },
                { text in text == "none" ? .some(nil) : ShortcutName(text).map { .some($0) } }),
            macSetting(
                "always-show-profile-name", "Always show profile name", onOff, \.alwaysShowsProfileName,
                text: { "\($0)" }, Bool.init),
        ]
        let hiding = [
            toggle("hide-when-switching-away", "Hide when switching away", \.hidesWhenSwitchingAway),
            toggle(
                "hide-keeps-always-on-top-notes", "Keep always-on-top notes visible when hiding",
                \.hideKeepsAlwaysOnTopNotes),
        ]
        let board = [
            toggle("board-title", "Show board title", \.boardLayout.showsTitle),
            Setting(
                key: "cards-before-show-more", title: "Cards before Show more", accepts: "1 to 100, or all",
                get: { $0.boardLayout.visiblePullRequests == 0 ? "all" : "\($0.boardLayout.visiblePullRequests)" },
                set: { config, text in
                    guard let count = text == "all" ? 0 : Int(text).flatMap({ $0 == 0 ? nil : $0 }),
                        BoardLayout.visiblePullRequestRange.contains(count)
                    else { return false }
                    config.boardLayout.visiblePullRequests = count
                    return true
                }),
            sectionOrder,
        ]
        let notes = [
            toggle("notes-start-collapsed", "Notes start collapsed", \.boardLayout.notesStartCollapsed),
            toggle("checklists", "Checklists in notes", \.showsChecklists),
            toggle("secure-notes", "Secure notes", \.secureNotesEnabled),
            toggle("hide-note-previews", "Hide note previews", \.hidesNotePreviews),
        ]
        let modules = [
            toggle("module-panels", "Panels behind modules", \.boardLayout.showsModulePanels),
            toggle("module-icons", "Module icons", \.boardLayout.showsModuleIcons),
        ]
        let pullRequests = [
            choice(
                "keep-finished-pull-requests", "Keep merged and closed", \.terminalCardKeepTime,
                [("no", .dontKeep), ("hour", .hour), ("day", .day), ("week", .week)]),
            choice(
                "group-pull-requests-by", "Group pull requests by", \.boardLayout.grouping,
                PullRequestGrouping.allCases.map { ($0.rawValue, $0) }),
            choice(
                "organization-order", "Organization order", \.boardLayout.ownerOrder,
                [("a-to-z", .alphabetical), ("most-cards", .mostCards)]),
            toggle(
                "always-show-organization-filter", "Always show organization filter",
                \.boardLayout.alwaysShowOwnerControl),
            toggle(
                "hide-notes-of-hidden-organizations", "Hide notes linked to hidden organizations",
                \.boardLayout.hidesNotesForHiddenOwners),
            toggle(
                "keep-only-selected-organizations", "Keep only selected organizations on disk",
                \.keepsOnlySelectedOwners),
        ]
        return [
            ("Every profile", mac), ("Hiding", hiding), ("Board", board), ("Notes", notes), ("Modules", modules),
            ("Pull requests", pullRequests),
        ] + config.modules.indices.map { (config.modules[$0].name, moduleSettings(config.modules[$0], at: $0)) }
    }

    private static let onOff = "true or false"

    private static func toggle(
        _ key: String, _ title: String, _ value: WritableKeyPath<SettingsConfig, Bool>
    ) -> Setting {
        Setting(
            key: key, title: title, accepts: onOff, get: { "\($0[keyPath: value])" },
            set: { config, text in
                guard let isOn = Bool(text) else { return false }
                config[keyPath: value] = isOn
                return true
            })
    }

    private static func choice<Value: Equatable>(
        _ key: String, _ title: String, _ value: WritableKeyPath<SettingsConfig, Value>, _ options: [(String, Value)]
    ) -> Setting {
        Setting(
            key: key, title: title, accepts: list(options.map(\.0)),
            get: { config in options.first { $0.1 == config[keyPath: value] }?.0 },
            set: { config, text in
                guard let option = options.first(where: { $0.0 == text }) else { return false }
                config[keyPath: value] = option.1
                return true
            })
    }

    private static func macSetting<Value>(
        _ key: String, _ title: String, _ accepts: String, _ value: WritableKeyPath<Mac, Value>,
        text: @escaping (Value) -> String, _ parse: @escaping (String) -> Value?
    ) -> Setting {
        Setting(
            key: key, title: title, accepts: accepts, get: { $0.mac.map { text($0[keyPath: value]) } },
            set: { config, text in
                guard let parsed = parse(text) else { return false }
                config.mac?[keyPath: value] = parsed
                return true
            })
    }

    private static var sectionOrder: Setting {
        let names: [(String, BoardLayout.Section)] = [
            ("needs-you", .needsYou), ("notes", .notes), ("waiting", .waiting), ("watching", .watching),
            ("merged", .merged),
        ]
        return Setting(
            key: "section-order", title: "Section order", accepts: "\(names.map(\.0).joined(separator: ", ")) in any order",
            get: { config in
                config.boardLayout.order.compactMap { section in names.first { $0.1 == section }?.0 }
                    .joined(separator: ", ")
            },
            set: { config, text in
                let order = text.split(separator: ",").map { name in
                    names.first { $0.0 == name.trimmingCharacters(in: .whitespaces) }?.1
                }
                guard !order.contains(nil), Set(order).count == names.count, order.count == names.count else {
                    return false
                }
                config.boardLayout.order = order.compactMap { $0 }
                return true
            })
    }

    /// A path names something on this Mac, so it's left out.
    private static func moduleSettings(_ module: Module, at index: Int) -> [Setting] {
        module.settings.compactMap { spec in
            let key = "\(modulePrefix)\(module.id).\(spec.id)"
            let accepts: String
            let parse: (String) -> JSONValue?
            switch spec.kind {
            case .toggle: (accepts, parse) = (onOff, { Bool($0).map { .bool($0) } })
            case .choice(let options, _): (accepts, parse) = (list(options), { .string($0) })
            case .number(let range, _):
                accepts = "\(range.lowerBound) to \(range.upperBound)"
                parse = { text in Int(text).flatMap { range.contains($0) ? .number(Double($0)) : nil } }
            case .path, .info: return nil
            }
            guard ModuleColors.isValidID(key) else { return nil }
            return Setting(
                key: key, title: spec.title, accepts: accepts,
                get: { config in
                    switch config.modules[index].values[spec.id].flatMap(spec.accepted) ?? spec.defaultValue {
                    case .bool(let isOn): "\(isOn)"
                    case .string(let option): try? ConfigEntry.string(option)
                    case .number(let number): ConfigEntry.number(number)
                    default: nil
                    }
                },
                set: { config, text in
                    guard let value = parse(text).flatMap(spec.accepted) else { return false }
                    config.modules[index].values[spec.id] = value
                    return true
                })
        }
    }

    private static func list(_ options: [String]) -> String {
        guard let last = options.last, options.count > 1 else { return options.first ?? "" }
        return options.count == 2
            ? "\(options[0]) or \(last)" : "\(options.dropLast().joined(separator: ", ")), or \(last)"
    }
}
