import StowCore
import SwiftUI

/// The parts of Settings, in the order the page lists them.
enum SettingsPage: String {
    case general, profiles, appearance, board, notes, modules, backup

    var title: String { rawValue.capitalized }
}

/// Settings that sit in one box.
struct SettingsSection: Identifiable {
    let id: String
    let page: SettingsPage
    /// The box's small heading, if it has one.
    let title: String
    var entries: [SettingsEntry]

    /// Sections with the same title on a page need IDs of their own.
    init(_ page: SettingsPage, title: String = "", id: String? = nil, _ entries: [SettingsEntry]) {
        self.id = id ?? "\(page.rawValue).\(title)"
        self.page = page
        self.title = title
        self.entries = entries
    }

    /// Where a search says its settings are, such as "Notes > Privacy".
    var path: String { title.isEmpty ? page.title : "\(page.title) > \(title)" }

    /// The section with only the entries that pass, or nil without any.
    func filter(_ passes: (SettingsEntry) -> Bool) -> SettingsSection? {
        var section = self
        section.entries.removeAll { !passes($0) }
        return section.entries.isEmpty ? nil : section
    }
}

/// One setting: the words that find it, and its row.
struct SettingsEntry: Identifiable {
    /// Stays the same whatever the setting's value. A checkbox has it as its identifier for UI automation.
    let id: String
    let title: String
    let hint: String
    /// Everyday words that find the setting besides those it shows.
    let keywords: String
    /// The module the setting needs on, if any.
    let moduleID: String?
    /// Builds the row. It runs in the row's own body, so what it reads redraws no other row.
    let row: @MainActor () -> AnyView

    init<Row: View>(
        _ id: String, _ title: String, hint: String = "", keywords: String = "", moduleID: String? = nil,
        @ViewBuilder row: @escaping @MainActor () -> Row
    ) {
        self.id = id
        self.title = title
        self.hint = hint
        self.keywords = keywords
        self.moduleID = moduleID
        self.row = { AnyView(row()) }
    }

    /// A setting with its control on the right, and `detail` under both when there is something to say.
    static func control<Control: View, Detail: View>(
        _ id: String, _ title: String, hint: String = "", keywords: String = "", moduleID: String? = nil,
        @ViewBuilder control: @escaping @MainActor () -> Control,
        @ViewBuilder detail: @escaping @MainActor () -> Detail = { EmptyView() }
    ) -> SettingsEntry {
        SettingsEntry(id, title, hint: hint, keywords: keywords, moduleID: moduleID) {
            SettingsRow(title, hint: hint, control: control)
            detail().settingsDetailInsets()
        }
    }

    /// A setting that is on or off: a checkbox, or a switch for a module.
    static func toggle<Detail: View>(
        _ id: String, _ title: String, hint: String = "", keywords: String = "", moduleID: String? = nil,
        isSwitch: Bool = false, get: @escaping @MainActor () -> Bool, set: @escaping @MainActor (Bool) -> Void,
        @ViewBuilder detail: @escaping @MainActor () -> Detail = { EmptyView() }
    ) -> SettingsEntry {
        SettingsEntry(id, title, hint: hint, keywords: keywords, moduleID: moduleID) {
            SettingsToggle(title, hint: hint, identifier: id, isSwitch: isSwitch, isOn: get(), set: set).equatable()
            detail().settingsDetailInsets()
        }
    }
}
