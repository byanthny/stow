import StowCore
import SwiftUI

/// Settings as one page: each part's title, then its settings in boxes.
struct SettingsView: View {
    let store: AppStore
    /// The profile these settings belong to.
    let profile: ProfileHandle
    @State private var state: SettingsState
    @Environment(\.stowTheme) private var theme

    init(store: AppStore, profile: ProfileHandle) {
        self.store = store
        self.profile = profile
        _state = State(initialValue: SettingsState(store: store))
    }

    var body: some View {
        ScrollView {
            SettingsList(catalog: SettingsCatalog(store: store, profile: profile, state: state)).padding(22)
        }
        .frame(width: 520, height: 690)
        .background(.stowBackground)
        .foregroundStyle(.stowText)
        .font(theme.font(size: 12))
        .environment(\.settingsHintFont, theme.font(size: 11))
        .preferredColorScheme(theme.colorScheme)
        .disabled(store.isRestoringBackup)
        .newProfileSheet(for: profile)
        .themeTransfer(state.theme)
    }
}

/// The settings that can be used now. A module's settings show while it's on.
struct SettingsList: View {
    let catalog: SettingsCatalog
    @Environment(\.stowTheme) private var theme

    var body: some View {
        let sections = shownSections
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                let startsPage = index == 0 || sections[index - 1].page != section.page
                VStack(alignment: .leading, spacing: 8) {
                    if startsPage { title(of: section.page) }
                    SettingsGroup {
                        if let heading = heading(of: section) { Text(heading) }
                    } rows: {
                        ForEach(Array(section.entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { SettingsHairline() }
                            SettingsEntryRow(entry: entry, store: catalog.store).equatable()
                        }
                    }
                }.padding(.top, index == 0 ? 0 : startsPage ? 26 : 14)
            }
        }
    }

    private var shownSections: [SettingsSection] {
        catalog.sections.map { section in
            var section = section
            section.entries.removeAll { $0.moduleID.map(catalog.store.isModuleOn) == false }
            return section
        }
    }

    /// A module's box starts with its name beside its switch, so it needs no heading.
    private func heading(of section: SettingsSection) -> String? {
        section.title.isEmpty || section.page == .modules ? nil : section.title
    }

    @ViewBuilder private func title(of page: SettingsPage) -> some View {
        Text(page.title).font(theme.font(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
        if let note = catalog.note(for: page) { SettingsMessage(text: note) }
    }
}

/// A setting's row. It's drawn again only when something it reads changes, not whenever the list is.
private struct SettingsEntryRow: View, Equatable {
    let entry: SettingsEntry
    let store: AppStore

    nonisolated static func == (old: SettingsEntryRow, new: SettingsEntryRow) -> Bool {
        old.entry.id == new.entry.id && old.entry.title == new.entry.title && old.entry.hint == new.entry.hint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { entry.row() }
    }
}
