import AppKit
import StowCore
import SwiftUI

// MARK: Profiles

/// Changes go through the profile manager, which saves them and reloads the list for every window.
extension SettingsCatalog {
    var profiles: [SettingsSection] {
        [
            SettingsSection(.profiles, profileListEntries),
            SettingsSection(.profiles, title: "Showing and hiding", [alwaysShowsName] + severalProfilesEntries),
        ]
    }

    private var profileListEntries: [SettingsEntry] {
        let list = "profiles.list"
        var entries = [
            SettingsEntry(list, "Profiles", keywords: "name color icon rename delete order move") {
                ProfileList(profile: profile) { problem in state.reportProfileProblem(problem, in: list) }
                ProfileProblem(state: state, id: list).settingsDetailInsets()
            },
            .control(
                "profiles.new", "New profile",
                hint: "A new profile starts empty, with GitHub off until you turn it on.", keywords: "add create"
            ) {
                Button("New profile…") { profile.manager?.requestNewProfile(from: profile.id) }
                    .accessibilityIdentifier("profiles.new")
            },
        ]
        // Stays after a reset, to say what came of it.
        if profile.manager?.indexNeedsReset == true || state.profileListStatus != nil {
            entries.append(resetEntry)
        }
        return entries
    }

    private var resetEntry: SettingsEntry {
        let id = "profiles.reset"
        return .control(id, "Reset profile list", keywords: "unreadable broken newer version") {
            if profile.manager?.indexNeedsReset == true {
                Button("Reset") { resetProfileList(id) }.accessibilityLabel("Reset profile list")
                    .accessibilityIdentifier("profiles.reset")
            }
        } detail: {
            if let manager = profile.manager, manager.indexNeedsReset {
                SettingsMessage(
                    text: manager.indexIsNewer
                        ? "A newer version of Stow saved the profile list, so profile order and open windows aren’t saved and profiles can’t change here. Update Stow, or reset the list to start a new one; the old one is kept as a backup."
                        : "Stow can’t read the profile list, so profile order and open windows aren’t saved and profiles can’t change. Reset it to start a new list; the old one is kept as a backup.",
                    color: .stowAmber)
            }
            if let status = state.profileListStatus {
                SettingsMessage(text: status).accessibilityIdentifier("profiles.status")
            }
            ProfileProblem(state: state, id: id)
        }
    }

    private var alwaysShowsName: SettingsEntry {
        let id = "profiles.alwaysShowName"
        return .toggle(
            id, "Always show profile name",
            hint: hasSeveralProfiles
                ? "Applies to every profile."
                : "Names and colors show once you have a second profile, or always with this setting.",
            keywords: "color title", get: { profile.manager?.alwaysShowsProfileName ?? false },
            set: { shows in
                guard let manager = profile.manager else { return }
                Task {
                    do {
                        try await manager.setAlwaysShowProfileName(shows)
                        state.reportProfileProblem(nil, in: id)
                    } catch {
                        state.reportProfileProblem(profileProblem(error, name: ""), in: id)
                    }
                }
            }
        ) {
            ProfileProblem(state: state, id: id)
        }
    }

    private var severalProfilesEntries: [SettingsEntry] {
        guard hasSeveralProfiles else { return [] }
        return [
            .toggle(
                "profiles.hidesWhenSwitchingAway", "Hide when switching away", hint: "Applies to this profile.",
                get: { store.base.hidesWhenSwitchingAway }, set: { store.setHidesWhenSwitchingAway($0) }),
            .toggle(
                "board.hideKeepsAlwaysOnTopNotes", "Keep always-on-top notes visible when hiding",
                hint: "Applies to this profile.", keywords: "hide pinned float",
                get: { store.base.hideKeepsAlwaysOnTopNotes }, set: { store.setHideKeepsAlwaysOnTopNotes($0) }),
        ]
    }

    private func resetProfileList(_ id: String) {
        guard let manager = profile.manager else { return }
        Task {
            do {
                let backup = try await manager.resetIndex()
                state.profileListStatus = "The old profile list was kept as \(backup.lastPathComponent)."
                state.reportProfileProblem(nil, in: id)
            } catch ProfileError.notFound {
                // Another copy of Stow fixed the list in the meantime.
                state.profileListStatus = "The profile list can be read again, so nothing was reset."
                state.reportProfileProblem(nil, in: id)
            } catch {
                state.reportProfileProblem(profileProblem(error, name: "The profile list"), in: id)
            }
        }
    }
}

/// Why the last change to profiles failed, under the setting it was for.
private struct ProfileProblem: View {
    let state: SettingsState
    let id: String

    var body: some View {
        if let problem = state.profileProblem, problem.id == id {
            SettingsMessage(text: problem.text, color: .stowRed).accessibilityIdentifier("profiles.problem")
        }
    }
}

/// Every profile, in the order the profile menus list them.
private struct ProfileList: View {
    /// The profile whose Settings window shows the list.
    let profile: ProfileHandle
    let report: (String?) -> Void

    var body: some View {
        let manager = profile.manager
        let profiles = manager?.profiles ?? []
        ForEach(Array(profiles.enumerated()), id: \.element.id) { position, entry in
            if position > 0 { SettingsHairline() }
            ProfileRow(
                entry: entry, position: position, count: profiles.count,
                profile: ProfileHandle(id: entry.id, manager: manager), settingsID: profile.id, report: report
            ).settingsRowInsets()
        }
    }
}

extension View {
    /// Shows the New profile sheet while the manager asks for it in this profile's Settings.
    func newProfileSheet(for profile: ProfileHandle) -> some View { modifier(NewProfilePresenter(profile: profile)) }
}

private struct NewProfilePresenter: ViewModifier {
    let profile: ProfileHandle
    @Environment(\.stowTheme) private var theme

    func body(content: Content) -> some View {
        let isShown = Binding(
            get: { profile.manager?.newProfileRequest == profile.id },
            set: { shown in
                guard !shown, let manager = profile.manager, manager.newProfileRequest == profile.id else { return }
                manager.newProfileRequest = nil
            })
        content.sheet(isPresented: isShown) { NewProfileSheet(profile: profile).environment(\.stowTheme, theme) }
    }
}

/// One profile in Settings → Profiles: its color, icon, and name, then its place in the list and Delete…. With one
/// profile only the color, icon, and name show, since the rest would have nothing to do.
private struct ProfileRow: View {
    let entry: ProfileEntry
    let position: Int
    let count: Int
    /// This row's profile.
    let profile: ProfileHandle
    /// The profile whose Settings window shows this row.
    let settingsID: UUID
    /// Shows why a change failed, or clears the message when one succeeds.
    let report: (String?) -> Void
    @Environment(\.stowTheme) private var theme
    @State private var name = ""
    /// A color picked but not yet written, so the well follows the pick at once.
    @State private var pendingColor: String?
    @State private var colorWrite: Task<Void, Never>?
    @State private var isPickingIcon = false
    @FocusState private var isEditingName: Bool

    var body: some View {
        HStack(spacing: 6) {
            ColorPicker(selection: color, supportsOpacity: false) { Text(verbatim: "Color for \(entry.name)") }
                .labelsHidden().fixedSize().accessibilityIdentifier(identifier("color"))
            Button {
                isPickingIcon = true
            } label: {
                ProfileIconView(icon: entry.icon, placeholder: "circle.dashed")
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.stowMuted).help("Choose an icon")
            .accessibilityLabel("Icon for \(entry.name)")
            .accessibilityValue(entry.icon?.displayable.map(\.spokenName) ?? "None")
            .accessibilityIdentifier(identifier("icon"))
            .popover(isPresented: $isPickingIcon, arrowEdge: .bottom) {
                ProfileIconPicker(entry: entry) { icon in
                    isPickingIcon = false
                    run { try await $0.setIcon(entry.id, to: icon) }
                }
                .environment(\.stowTheme, theme)
            }
            TextField("Name of \(entry.name)", text: $name, prompt: Text("Name"))
                .labelsHidden().focused($isEditingName).onSubmit(rename)
                .accessibilityIdentifier(identifier("name"))
            if count > 1 {
                Button {
                    run { try await $0.move(entry.id, by: -1) }
                } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(position == 0).accessibilityLabel("Move \(entry.name) up")
                .accessibilityIdentifier(identifier("moveUp"))
                Button {
                    run { try await $0.move(entry.id, by: 1) }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .disabled(position == count - 1).accessibilityLabel("Move \(entry.name) down")
                .accessibilityIdentifier(identifier("moveDown"))
                Button("Delete…", action: confirmDelete)
                    .accessibilityLabel("Delete \(entry.name)").accessibilityIdentifier(identifier("delete"))
            }
        }
        .onAppear { name = entry.name }
        .onChange(of: entry.name) { _, current in
            if !isEditingName { name = current }
        }
        .onChange(of: isEditingName) { _, editing in
            if !editing { rename() }
        }
    }

    /// An identifier for one of this row's controls, ending in the profile's ID so UI automation can tell rows apart.
    private func identifier(_ control: String) -> String { "profiles.\(control).\(entry.id.uuidString)" }

    /// The well's color. The color panel reports every step of a drag, so the write waits until the pick settles.
    private var color: Binding<Color> {
        Binding(
            get: { Color(stowHex: pendingColor ?? entry.color) },
            set: { picked in
                let hex = picked.stowHex
                guard hex.caseInsensitiveCompare(pendingColor ?? entry.color) != .orderedSame else { return }
                pendingColor = hex
                colorWrite?.cancel()
                let id = entry.id
                let current = entry.name
                colorWrite = Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled, let manager = profile.manager else { return }
                    do {
                        try await manager.setColor(id, to: hex)
                        report(nil)
                    } catch {
                        report(profileProblem(error, name: current))
                    }
                    // A pick made while this wrote stays in the well until its own write.
                    if pendingColor == hex { pendingColor = nil }
                }
            })
    }

    /// Saves a changed name. One the manager refuses, such as an empty or duplicate name, goes back to the saved one.
    private func rename() {
        let draft = name
        guard ProfileIdentity.sanitizedName(draft) != entry.name else {
            name = entry.name
            return
        }
        let id = entry.id
        run({ try await $0.rename(id, to: draft) }, failed: { name = profile.entry?.name ?? entry.name })
    }

    private func confirmDelete() {
        let choice = StowAlert.run(
            "Delete \(entry.name)?",
            "Stow closes the profile and moves its folder, with its notes and settings, to the Trash. You can put it back from the Trash until you empty it.",
            buttons: ["Move to Trash", "Cancel"], firstIsDestructive: true)
        guard choice == 0 else { return }
        // When this window closes with the profile, the manager says why a deletion failed instead.
        let settingsID = settingsID
        run { try await $0.delete(entry.id, askedFrom: settingsID) }
    }

    /// Runs a change through the profile manager and reports why it failed, if it did.
    private func run(
        _ change: @escaping @MainActor (ProfileManager) async throws -> Void, failed: (@MainActor () -> Void)? = nil
    ) {
        guard let manager = profile.manager else { return }
        let current = entry.name
        Task {
            do {
                try await change(manager)
                report(nil)
            } catch {
                report(profileProblem(error, name: current))
                failed?()
            }
        }
    }
}

/// Chooses a profile's icon: none, a common SF Symbol, any SF Symbol by name, or one emoji.
private struct ProfileIconPicker: View {
    let entry: ProfileEntry
    let choose: (ProfileIcon?) -> Void
    @Environment(\.stowTheme) private var theme
    @State private var symbolName = ""
    @State private var emoji = ""
    @State private var problem: String?

    /// A common symbol and the name VoiceOver reads for it.
    private struct Symbol: Identifiable {
        let id: String
        let label: String
    }

    /// Common symbols for kinds of work and life.
    private static let symbols = [
        Symbol(id: "briefcase", label: "Briefcase"), Symbol(id: "house", label: "House"),
        Symbol(id: "person", label: "Person"), Symbol(id: "star", label: "Star"), Symbol(id: "heart", label: "Heart"),
        Symbol(id: "bolt", label: "Bolt"), Symbol(id: "leaf", label: "Leaf"), Symbol(id: "book", label: "Book"),
        Symbol(id: "hammer", label: "Hammer"), Symbol(id: "paintbrush", label: "Paintbrush"),
        Symbol(id: "graduationcap", label: "Graduation cap"), Symbol(id: "globe", label: "Globe"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Icon for \(entry.name)").font(theme.font(size: 12, weight: .semibold))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 4), count: 6), spacing: 4) {
                ForEach(Self.symbols) { symbol in
                    let isChosen = entry.icon == .symbol(symbol.id)
                    Button {
                        choose(.symbol(symbol.id))
                    } label: {
                        Image(systemName: symbol.id).font(theme.font(size: 14)).frame(width: 28, height: 28)
                            .background(
                                isChosen ? AnyShapeStyle(.stowSurface) : AnyShapeStyle(Color.clear),
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(symbol.label)
                    .accessibilityLabel(symbol.label).accessibilityAddTraits(isChosen ? .isSelected : [])
                    .accessibilityIdentifier("profiles.iconPicker.symbol.\(symbol.id)")
                }
            }
            Button("None") { choose(nil) }.accessibilityIdentifier("profiles.iconPicker.none")
            HStack {
                TextField("Symbol name", text: $symbolName).onSubmit(useSymbol)
                    .accessibilityIdentifier("profiles.iconPicker.symbolName")
                Button("Use", action: useSymbol).accessibilityLabel("Use symbol")
                    .accessibilityIdentifier("profiles.iconPicker.useSymbol")
                    .disabled(symbolName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                TextField("Emoji", text: $emoji).onSubmit(useEmoji)
                    .accessibilityIdentifier("profiles.iconPicker.emoji")
                Button("Use", action: useEmoji).accessibilityLabel("Use emoji")
                    .accessibilityIdentifier("profiles.iconPicker.useEmoji")
                    .disabled(emoji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let problem {
                Text(problem).font(theme.font(size: 11)).foregroundStyle(.stowRed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(theme.font(size: 12)).foregroundStyle(.stowText).padding(14).frame(width: 236)
    }

    /// Any SF Symbol by name, if this Mac has it.
    private func useSymbol() {
        let name = symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let icon = ProfileIcon.validated(.symbol(name)), icon.displayable != nil else {
            problem = "There’s no SF Symbol named “\(name)”."
            return
        }
        choose(icon)
    }

    private func useEmoji() {
        let text = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let icon = ProfileIcon.validated(.emoji(text)) else {
            problem = "Enter a single emoji."
            return
        }
        choose(icon)
    }
}

/// New profile…: a name and a color. The profile is created empty, with GitHub off, and opens.
struct NewProfileSheet: View {
    let profile: ProfileHandle
    @Environment(\.stowTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color: String
    @State private var problem: String?
    @State private var isCreating = false
    @FocusState private var isNameFocused: Bool

    init(profile: ProfileHandle) {
        self.profile = profile
        _color = State(initialValue: ProfilePalette.firstUnused(among: profile.manager?.profiles.map(\.color) ?? []))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New profile").font(theme.font(size: 14, weight: .semibold))
            TextField("Name", text: $name).focused($isNameFocused).onSubmit(create)
                .accessibilityIdentifier("newProfile.name")
            HStack {
                Text("Color")
                Spacer()
                ColorPicker(
                    "Color", selection: Binding(get: { Color(stowHex: color) }, set: { color = $0.stowHex }),
                    supportsOpacity: false
                )
                .labelsHidden().accessibilityIdentifier("newProfile.color")
            }
            Text("A new profile starts empty, with GitHub off until you turn it on.")
                .font(theme.font(size: 11)).foregroundStyle(.stowMuted).fixedSize(horizontal: false, vertical: true)
            if let problem {
                Text(problem).font(theme.font(size: 11)).foregroundStyle(.stowRed)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("newProfile.problem")
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("newProfile.cancel")
                Button("Create", action: create).keyboardShortcut(.defaultAction).disabled(isCreating)
                    .accessibilityIdentifier("newProfile.create")
            }
        }
        .padding(20).frame(width: 340)
        .font(theme.font()).foregroundStyle(.stowText).background(.stowBackground)
        .preferredColorScheme(theme.colorScheme)
        .onAppear { isNameFocused = true }
    }

    private func create() {
        guard !isCreating, let manager = profile.manager else { return }
        isCreating = true
        let name = name
        let color = color
        Task {
            defer { isCreating = false }
            do {
                let entry = try await manager.createProfile(name: name, color: color)
                dismiss()
                await manager.open(entry.id)
            } catch {
                problem = profileProblem(error, name: name)
            }
        }
    }
}

/// A profile's icon: an SF Symbol this Mac has, or an emoji. Without one it shows `placeholder`, if given.
struct ProfileIconView: View {
    let icon: ProfileIcon?
    var placeholder: String?

    var body: some View {
        switch icon?.displayable {
        case .symbol(let name)?: Image(systemName: name)
        case .emoji(let text)?: Text(verbatim: text)
        case nil: if let placeholder { Image(systemName: placeholder) }
        }
    }
}

extension ProfileIcon {
    /// The icon when this Mac can show it: nil for a symbol that macOS does not have, such as one from a newer
    /// release on a profile copied from another Mac.
    var displayable: ProfileIcon? {
        if case .symbol(let name) = self, NSImage(systemSymbolName: name, accessibilityDescription: nil) == nil {
            return nil
        }
        return self
    }

    /// What VoiceOver reads for the icon in Settings.
    var spokenName: String {
        switch self {
        case .symbol(let name): name
        case .emoji(let text): text
        }
    }
}

extension Color {
    /// The color as `#RRGGBB` in sRGB, the form profile identities keep.
    var stowHex: String {
        let color = NSColor(self).usingColorSpace(.sRGB) ?? NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        return RGBColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent).hex
    }
}

/// Why a change to profiles failed, as Settings and the deletion alert say it. Nil when there is nothing to say, as
/// when the person kept a profile open after its changes could not be saved.
func profileProblem(_ error: any Error, name: String) -> String? {
    if error is CancellationError { return nil }
    switch error as? ProfileError {
    case .emptyName?: return "Enter a name for the profile."
    case .duplicateName?: return "Another profile already uses that name."
    case .invalidColor?: return "Choose another color."
    case .invalidIcon?: return "Choose an SF Symbol or a single emoji."
    case .inUse?: return "\(name) is open in another copy of Stow. Quit it, then try again."
    case .lastProfile?: return "The last profile can’t be deleted."
    case .notFound?: return "\(name) is no longer in the profile list."
    case .indexNeedsReset?: return "Reset the profile list first."
    case .invalidIdentity?: return "\(name)’s identity file can’t be read, so Stow left it unchanged."
    case .newerIdentity?:
        return "A newer version of Stow saved \(name), so this version leaves its name, color, and icon unchanged."
    case .unwritable?:
        return "Stow couldn’t save the change. Check that the data folder can be written to and has space."
    case .invalidIndex?, .newerIndex?, nil: return "Stow couldn’t read the profile list."
    }
}
