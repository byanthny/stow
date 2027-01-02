import StowCore
import SwiftUI

/// Settings as one page: each part's title, then its settings in boxes. A search shows only the settings it finds.
struct SettingsView: View {
    let store: AppStore
    /// The profile these settings belong to.
    let profile: ProfileHandle
    @State private var state: SettingsState
    @State private var search = ""
    @Environment(\.stowTheme) private var theme
    private static let top = "settings.top"

    init(store: AppStore, profile: ProfileHandle) {
        self.store = store
        self.profile = profile
        _state = State(initialValue: SettingsState(store: store))
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsSearchField(text: $search).padding(.horizontal, 22).padding(.vertical, 14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    SettingsList(
                        catalog: SettingsCatalog(store: store, profile: profile, state: state), search: search
                    ).padding(22).id(Self.top)
                }.onChange(of: search) { proxy.scrollTo(Self.top, anchor: .top) }
            }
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
        .settingsTransfer(state.config)
    }
}

/// Finds settings by their words. ⌘F moves to it and Escape clears it.
private struct SettingsSearchField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.stowMuted).accessibilityHidden(true)
            TextField("Search settings", text: $text, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain).labelsHidden().focused($isFocused).onExitCommand { text = "" }
                .accessibilityLabel("Search settings").accessibilityIdentifier("settings.search")
                .overlay(alignment: .leading) {
                    // A prompt takes the text's color, not the muted one.
                    if text.isEmpty {
                        Text("Search").foregroundStyle(.stowMuted).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            if !text.isEmpty {
                QuietIconButton(symbol: "xmark.circle.fill", label: "Clear search") {
                    text = ""
                    isFocused = true
                }
            }
        }
        .padding(.leading, 10).padding(.trailing, 4).frame(height: 30)
        .background(.stowSurface, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.035)) }
        .background {
            Button("Search settings") { isFocused = true }.keyboardShortcut("f").hidden().accessibilityHidden(true)
        }
    }
}

/// The settings in their boxes: all that can be used now, or those a search finds, each under where it belongs.
struct SettingsList: View {
    let catalog: SettingsCatalog
    var search = ""
    @Environment(\.stowTheme) private var theme

    var body: some View {
        let query = SettingsQuery(search)
        let sections = query.isEmpty ? catalog.usableSections : catalog.sections(matching: query)
        VStack(alignment: .leading, spacing: 0) {
            if !query.isEmpty { SettingsMessage(text: found(sections)).padding(.bottom, 14) }
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                let previous = index > 0 ? sections[index - 1] : nil
                let startsPage = query.isEmpty && previous?.page != section.page
                VStack(alignment: .leading, spacing: 8) {
                    if startsPage { title(of: section.page) }
                    SettingsGroup {
                        if query.isEmpty {
                            // A module's box starts with its name beside its switch, so it needs no heading.
                            if !section.title.isEmpty, section.page != .modules { Text(section.title) }
                        } else if previous?.path != section.path {
                            Text(section.path)
                        }
                    } rows: {
                        ForEach(Array(section.entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { SettingsHairline() }
                            SettingsEntryRow(entry: entry, store: catalog.store).equatable()
                        }
                    }
                }.padding(.top, index == 0 ? 0 : startsPage ? 26 : 14)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func found(_ sections: [SettingsSection]) -> String {
        let count = sections.reduce(0) { $0 + $1.entries.count }
        guard count > 0 else { return "No settings match. Try another word, such as “font” or “login”." }
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(count) \(count == 1 ? "setting" : "settings") for “\(text)”"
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
        // A search also finds the settings of a module that's off.
        let moduleOff = entry.moduleID.flatMap { store.isModuleOn($0) ? nil : store.name(of: $0) }
        VStack(alignment: .leading, spacing: 0) { entry.row() }
            .disabled(moduleOff != nil)
            .environment(\.settingsNotice, moduleOff.map { "Turn on \($0) to use this." })
    }
}
