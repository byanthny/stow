import AppKit
import StowCore
import StowExtensionSDK
import StowGitHub
import SwiftUI

// MARK: Modules

/// Each module has a switch, and its settings under it while it's on.
extension SettingsCatalog {
    var modules: [SettingsSection] {
        [look, github] + store.optionalModules.map(section(of:)) + [accessories]
    }

    /// How the board tells modules apart.
    private var look: SettingsSection {
        let keywords = "module color background icon tell apart tint theme"
        return SettingsSection(
            .modules, title: "On the board", id: "modules.look",
            [
                .toggle(
                    "board.showsModulePanels", "Panels behind modules",
                    hint: "Gives each module’s sections and cards a color: a faint one from your theme, or your own.",
                    keywords: keywords, get: { store.base.boardLayout.showsModulePanels },
                    set: { store.setShowsModulePanels($0) }
                ) {
                    if store.base.boardLayout.showsModulePanels { ModuleColorPickers(store: store) }
                },
                .toggle(
                    "board.showsModuleIcons", "Module icons",
                    hint: "A small icon beside each section’s name says which module it comes from.",
                    keywords: keywords, get: { store.base.boardLayout.showsModuleIcons },
                    set: { store.setShowsModuleIcons($0) }),
            ])
    }

    private func moduleSwitch(_ id: String, _ title: String, summary: String, keywords: String) -> SettingsEntry {
        .toggle(
            id, title, hint: summary, keywords: keywords, isSwitch: true, get: { store.isModuleOn(id) },
            set: { store.setModule(id, on: $0) })
    }

    /// The module's switch and the settings its manifest declares.
    private func section(of module: OptionalModule) -> SettingsSection {
        let toggle = moduleSwitch(
            module.id, module.name, summary: module.manifest.summary, keywords: module.manifest.enableTitle)
        let settings = module.manifest.settings.compactMap { entry(for: $0, of: module.id) }
        // The host can't tell whether a module's cards can be dismissed until one is.
        let hasDismissed = store.dismissedCards.contains { $0.item.moduleID == module.id }
        let dismissed = hasDismissed || state.restoredModules.contains(module.id) ? [dismissedEntry(module.id)] : []
        return SettingsSection(
            .modules, title: module.name, id: "modules.\(module.id)", [toggle] + settings + dismissed)
    }

    private func entry(for setting: ModuleSettingSpec, of moduleID: String) -> SettingsEntry? {
        let id = "\(moduleID)/\(setting.id)"
        let value = ModuleSettingValue(store: store, moduleID: moduleID, settingID: setting.id)
        switch setting.kind {
        case .toggle:
            return .toggle(
                id, setting.title, moduleID: moduleID, get: { value.isOn.wrappedValue },
                set: { value.isOn.wrappedValue = $0 })
        case .choice(let options, _):
            return .control(id, setting.title, keywords: options.joined(separator: " "), moduleID: moduleID) {
                SettingsPicker(setting.title, identifier: id, selection: value.option) {
                    ForEach(options, id: \.self) { Text(verbatim: $0) }
                }
            }
        case .number(let range, _):
            return .control(id, setting.title, moduleID: moduleID) {
                Stepper(value: value.number, in: range) {
                    Text(value.number.wrappedValue, format: .number).monospacedDigit()
                }.fixedSize().accessibilityLabel(setting.title).accessibilityIdentifier(id)
            }
        // Nothing to change here.
        case .path, .info: return nil
        }
    }

    private func dismissedEntry(_ moduleID: String) -> SettingsEntry {
        let title = "Dismissed \(store.manifest(of: moduleID)?.itemNoun ?? "card")s"
        return SettingsEntry("\(moduleID)/dismissed", title, keywords: "restore hidden", moduleID: moduleID) {
            DismissedCards(store: store, state: state, moduleID: moduleID, title: title)
        }
    }

    private var accessories: SettingsSection {
        let sample = SettingsEntry.toggle(
            "accessories.sample", "Sample board accessory",
            hint: "A small bundled example. Once it’s on, each note’s ⋯ menu can add it to that note.",
            keywords: "example extension", get: { store.sampleEnabled() }, set: { _ in store.toggleSample() })
        let missing = store.base.extensionInstances.filter { $0.moduleID != store.sampleID }.map { instance in
            SettingsEntry.control(
                "accessories.\(instance.id)", instance.moduleID, hint: "Not installed; settings preserved"
            ) {}
        }
        return SettingsSection(.modules, title: "Accessories", [sample] + missing)
    }
}

/// A panel color and a card color for each module that's on. Until one is picked, it shows the theme's.
private struct ModuleColorPickers: View {
    let store: AppStore

    var body: some View {
        let modules = store.enabledModules
        if modules.isEmpty {
            SettingsMessage(text: "Turn on a module to pick its colors.")
        } else {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(modules, id: \.self) { id in
                    let name = store.name(of: id)
                    let colors = store.theme.snapshot.panel(of: id)
                    GridRow {
                        Text(verbatim: name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        picker("Panel", shows: colors.fill, \.panel, of: id, name)
                        picker("Cards", shows: colors.card, \.cards, of: id, name)
                        Button("Reset") { store.resetModuleColors(of: id) }
                            .disabled(store.base.appearance.moduleColors[id] == nil)
                            .accessibilityLabel("Reset \(name) colors")
                    }
                }
            }
        }
    }

    private func picker(
        _ title: String, shows hex: String, _ part: WritableKeyPath<ModuleColors, String?>, of id: String,
        _ name: String
    ) -> some View {
        ColorPicker(
            title,
            selection: Binding(
                get: { Color(stowHex: hex) },
                set: { store.setModuleColor(part, of: id, to: $0.stowHex) }),
            supportsOpacity: false
        ).fixedSize().accessibilityLabel("\(name) \(title.lowercased()) color")
    }
}

/// A module's setting as its control reads and writes it.
@MainActor struct ModuleSettingValue {
    let store: AppStore
    let moduleID: String
    let settingID: String

    private var value: JSONValue {
        get { store.moduleSetting(settingID, of: moduleID) }
        nonmutating set { store.setModuleSetting(settingID, of: moduleID, to: newValue) }
    }

    var isOn: Binding<Bool> { Binding(get: { value == .bool(true) }, set: { value = .bool($0) }) }

    var option: Binding<String> {
        Binding(get: { if case .string(let option) = value { option } else { "" } }, set: { value = .string($0) })
    }

    var number: Binding<Int> {
        Binding(
            get: { if case .number(let number) = value { Int(exactly: number) ?? .max } else { 0 } },
            set: { value = .number(Double($0)) })
    }
}

/// A menu of choices, with its title beside it in the row.
struct SettingsPicker<Value: Hashable, Options: View>: View {
    private let title: String
    private let identifier: String
    @Binding private var selection: Value
    private let options: Options

    init(_ title: String, identifier: String, selection: Binding<Value>, @ViewBuilder options: () -> Options) {
        self.title = title
        self.identifier = identifier
        self._selection = selection
        self.options = options()
    }

    var body: some View {
        Picker(title, selection: $selection) { options }.pickerStyle(.menu).labelsHidden().fixedSize()
            .accessibilityIdentifier(identifier)
    }
}

/// A module's dismissed cards, each with a way back to the board.
private struct DismissedCards: View {
    let store: AppStore
    let state: SettingsState
    let moduleID: String
    let title: String
    @Environment(\.settingsHintFont) private var hintFont

    var body: some View {
        let dismissed = store.dismissedCards.filter { $0.item.moduleID == moduleID }
        SettingsRow(title, hint: dismissed.isEmpty ? "Nothing dismissed." : "") {}
        ForEach(dismissed, id: \.item) { item, title in
            HStack {
                Text(verbatim: title).font(hintFont).lineLimit(2)
                Spacer()
                Button("Restore") {
                    state.restoredModules.insert(moduleID)
                    store.restoreDismissal(item)
                }.accessibilityLabel("Restore \(title)")
            }.settingsDetailInsets()
        }
    }
}

// MARK: GitHub

extension SettingsCatalog {
    private var layout: BoardLayout { store.base.boardLayout }

    private var github: SettingsSection {
        let id = GitHubModuleID.module
        let toggle = moduleSwitch(
            id, store.name(of: id), summary: store.manifest(of: id)?.summary ?? "",
            keywords: "gh show pull requests reviews")
        return SettingsSection(
            .modules, title: toggle.title, id: "modules.\(id)", [toggle] + pullRequests + organizations + connection)
    }

    private var pullRequests: [SettingsEntry] {
        let id = GitHubModuleID.module
        let (keepTime, grouping) = ("board.terminalCardKeepTime", "board.grouping")
        return [
            .toggle(
                "github.keepsReviewedPullRequests", "Keep pull requests you’ve reviewed",
                hint: "Adds one GitHub search to each refresh.", keywords: "watching", moduleID: id,
                get: { store.base.keepsReviewedPullRequests }, set: { store.setKeepsReviewedPullRequests($0) }),
            .control(
                keepTime, "Keep merged and closed",
                hint:
                    "Unpinned merged and closed pull requests leave after this long; pinned ones stay. A shorter time removes them at once, and a longer one doesn’t bring them back. Notes stay.",
                keywords: "hour day week remove expire", moduleID: id
            ) {
                SettingsPicker(
                    "Keep merged and closed", identifier: keepTime,
                    selection: Binding(
                        get: { store.base.terminalCardKeepTime }, set: { store.setTerminalCardKeepTime($0) })
                ) {
                    Text("Don’t keep").tag(TerminalCardKeepTime.dontKeep)
                    Text("An hour").tag(TerminalCardKeepTime.hour)
                    Text("A day").tag(TerminalCardKeepTime.day)
                    Text("A week").tag(TerminalCardKeepTime.week)
                }
            },
            .control(
                grouping, "Group pull requests by",
                hint: "An organization is the GitHub organization or user a repository belongs to.",
                keywords: "organization repository owner nothing", moduleID: id
            ) {
                SettingsPicker(
                    "Group pull requests by", identifier: grouping,
                    selection: Binding(get: { store.grouping }, set: { store.setGrouping($0) })
                ) {
                    ForEach(PullRequestGrouping.allCases, id: \.self) { Text($0.title) }
                }
            },
        ]
    }

    private var organizations: [SettingsEntry] {
        let id = GitHubModuleID.module
        let order = "board.ownerOrder"
        return [
            .control(order, "Organization order", keywords: "sort alphabetical", moduleID: id) {
                Picker(
                    "Organization order",
                    selection: Binding(get: { layout.ownerOrder }, set: { store.setOwnerOrder($0) })
                ) {
                    Text("A to Z").tag(BoardLayout.OwnerOrder.alphabetical)
                    Text("Most cards first").tag(BoardLayout.OwnerOrder.mostCards)
                }.pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityIdentifier(order)
            },
            .toggle(
                "board.alwaysShowOwnerControl", "Always show organization filter", moduleID: id,
                get: { layout.alwaysShowOwnerControl }, set: { store.setAlwaysShowOwnerControl($0) }),
            .toggle(
                "board.hidesNotesForHiddenOwners", "Hide notes linked to hidden organizations", moduleID: id,
                get: { layout.hidesNotesForHiddenOwners }, set: { store.setHidesNotesForHiddenOwners($0) }),
            .toggle(
                "board.keepsOnlySelectedOwners", "Keep only selected organizations on disk",
                hint: "Leaves other organizations’ pull requests out of this profile’s files and backups. Pins are kept."
                    + (store.base.ownerSelection.isAll ? " Every organization is selected now, so all are kept." : ""),
                keywords: "privacy save", moduleID: id, get: { store.base.keepsOnlySelectedOwners },
                set: { store.setKeepsOnlySelectedOwners($0) }),
        ]
    }

    private var connection: [SettingsEntry] {
        let id = GitHubModuleID.module
        var entries: [SettingsEntry] = [
            SettingsEntry("github.executable", "GitHub CLI location", keywords: "choose gh command line cli path", moduleID: id) {
                let path = store.base.ghExecutablePath
                let missing = "Stow can’t find gh. Install the GitHub CLI, or choose where it is."
                SettingsRow("GitHub CLI location", hint: store.needsGitHubCLI ? missing : path ?? "Found automatically") {
                    if store.needsGitHubCLI { GitHubCLIButton() }
                    Button("Choose gh…") { store.chooseGH() }
                    if path != nil {
                        Button("Reset") { store.setExecutablePath(nil) }.accessibilityLabel("Reset GitHub CLI location")
                    }
                }
            }
        ]
        if store.base.viewerLogin != nil {
            entries.append(
                .control("github.viewer", "Last connected as", keywords: "account login user", moduleID: id) {
                    Text(store.base.viewerLogin ?? "").foregroundStyle(.stowMuted)
                })
        }
        return entries + [dismissedEntry(id)]
    }
}

/// Opens the GitHub CLI's page, where it can be installed from.
struct GitHubCLIButton: View {
    var body: some View {
        Button("Get GitHub CLI") {
            if let url = URL(string: "https://cli.github.com") { AppStore.openLink(url) }
        }.controlSize(.small).accessibilityIdentifier("github.getCLI")
    }
}

extension AppStore {
    /// Asks for the `gh` to use, and says why when Stow can't use the one chosen.
    fileprivate func chooseGH() {
        let panel = NSOpenPanel()
        panel.title = "Choose the GitHub CLI executable"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard GHClient.isUsableExecutable(atPath: url.path, excluding: dataFolder) else {
            StowAlert.run(
                "Stow can't use that file",
                "Choose the gh executable from a GitHub CLI installation, such as /opt/homebrew/bin/gh. It must be named gh, be changeable only by you or an administrator, and sit outside Stow's data folder.",
                buttons: ["OK"])
            return
        }
        setExecutablePath(url.path)
    }
}
