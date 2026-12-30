import AppKit
import StowCore
import StowGitHub
import StowSampleExtension
import SwiftUI

struct SettingsView: View {
    @Bindable var store: AppStore
    /// The profile these settings belong to, for Settings → Profiles.
    let profile: ProfileHandle
    @Environment(\.stowTheme) private var theme
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ProfilesSettingsView(store: store, profile: profile)
                Divider()
                AppearanceView(store: store)
                Divider()
                BoardSettingsView(store: store, profile: profile)
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("GitHub").font(theme.font(size: 14, weight: .semibold))
                    SettingsToggle(
                        "Show pull requests",
                        isOn: Binding(get: { store.base.githubEnabled }, set: { store.setGitHubEnabled($0) }))
                    Text("Uses your existing gh login. Notes work independently.").font(theme.font(size: 11))
                        .foregroundStyle(
                            .secondary)
                    SettingsToggle(
                        "Keep pull requests you’ve reviewed", identifier: "github.keepsReviewedPullRequests",
                        isOn: Binding(
                            get: { store.base.keepsReviewedPullRequests },
                            set: { store.setKeepsReviewedPullRequests($0) }))
                    Text("Adds one GitHub search to each refresh.").font(theme.font(size: 11))
                        .foregroundStyle(.secondary)
                    HStack {
                        Text(store.base.ghExecutablePath ?? "Find gh automatically").font(theme.font(size: 11)).lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Choose gh…") { chooseGH() }
                        if store.base.ghExecutablePath != nil { Button("Reset") { store.setExecutablePath(nil) } }
                    }
                    if let viewer = store.base.viewerLogin {
                        Text("Last connected as \(viewer)").font(theme.font(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Accessories").font(theme.font(size: 14, weight: .semibold))
                    SettingsToggle(
                        "Sample board accessory",
                        isOn: Binding(get: { store.sampleEnabled() }, set: { _ in store.toggleSample() }))
                    Text("A small bundled example. Once it’s on, each note’s ⋯ menu can add it to that note.")
                        .font(theme.font(size: 11)).foregroundStyle(.secondary)
                    SettingsToggle(
                        "Sample cards",
                        isOn: Binding(get: { store.sampleCardsEnabled }, set: { store.setSampleCards(enabled: $0) }))
                    if store.sampleCardsEnabled {
                        Stepper(
                            "\(store.sampleCardCount) cards",
                            value: Binding(get: { store.sampleCardCount }, set: { store.setSampleCardCount($0) }),
                            in: SyntheticModule.itemCounts
                        ).font(theme.font(size: 12)).accessibilityIdentifier("settings.sampleCardCount")
                    }
                    Text("A bundled example module: synthetic cards in their own section, made on this Mac without the network.")
                        .font(theme.font(size: 11)).foregroundStyle(.secondary)
                    ForEach(store.base.extensionInstances.filter { $0.moduleID != store.sampleID }) { instance in
                        HStack {
                            Text(instance.moduleID).font(theme.font(size: 11))
                            Spacer()
                            Text("Not installed; settings preserved").font(theme.font(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("Dismissed pull requests").font(theme.font(size: 14, weight: .semibold))
                    let dismissed = store.dismissedCards
                    if dismissed.isEmpty {
                        Text("Nothing dismissed.").font(theme.font(size: 11)).foregroundStyle(.secondary)
                    }
                    ForEach(dismissed, id: \.item) { item, title in
                        HStack {
                            Text(verbatim: title).font(theme.font(size: 11)).lineLimit(2)
                            Spacer()
                            Button("Restore") { store.restoreDismissal(item) }
                        }
                    }
                }
                Divider()
                DataTransferView(store: store)
                Divider()
                UpdateSettingsView(profile: profile)
                Divider()
                if let manager = profile.manager, !manager.isDemo {
                    DesktopSettingsView(desktop: manager.desktop, showsEveryProfile: manager.profiles.count > 1)
                    Divider()
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Local data").font(theme.font(size: 14, weight: .semibold))
                    Text("Notes, cached pull requests, and settings are stored on this Mac. No analytics or sync.")
                        .font(theme.font(size: 11)).foregroundStyle(.secondary)
                    Button("Show data folder") {
                        NSWorkspace.shared.selectFile(
                            store.stateURL.path,
                            inFileViewerRootedAtPath: store.stateURL.deletingLastPathComponent().path)
                    }
                }
            }.padding(22)
        }.frame(width: 520, height: 690)
            .background(.stowBackground)
            .foregroundStyle(.stowText)
            .font(theme.font())
            .preferredColorScheme(theme.colorScheme)
            .disabled(store.isRestoringBackup)
    }

    private func chooseGH() {
        let panel = NSOpenPanel()
        panel.title = "Choose the GitHub CLI executable"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard GHClient.isUsableExecutable(atPath: url.path, excluding: store.dataFolder) else {
            StowAlert.run(
                "Stow can't use that file",
                "Choose the gh executable from a GitHub CLI installation, such as /opt/homebrew/bin/gh. It must be named gh, not setuid or setgid, not writable by its group or other users, and outside Stow's data folder.",
                buttons: ["OK"])
            return
        }
        store.setExecutablePath(url.path)
    }
}

/// Board layout preferences, then how the profile keeps cards and notes. Each has a default; nothing here is
/// required.
private struct BoardSettingsView: View {
    @Bindable var store: AppStore
    let profile: ProfileHandle
    @Environment(\.stowTheme) private var theme
    private var layout: BoardLayout { store.base.boardLayout }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Board").font(theme.font(size: 14, weight: .semibold))
            SettingsToggle(
                "Show board title",
                isOn: Binding(get: { layout.showsTitle }, set: { store.setShowsBoardTitle($0) }))
            Text("Section order").font(theme.font(size: 11)).foregroundStyle(.secondary)
            ForEach(Array(layout.order.enumerated()), id: \.element) { index, section in
                HStack(spacing: 6) {
                    Text(section.title).font(theme.font(size: 12))
                    Spacer()
                    Button {
                        store.moveBoardSection(section, by: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }.disabled(index == 0).accessibilityLabel("Move \(section.title) up")
                    Button {
                        store.moveBoardSection(section, by: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }.disabled(index == layout.order.count - 1).accessibilityLabel("Move \(section.title) down")
                }
            }
            HStack {
                Text("Pull requests before Show more")
                Spacer()
                Picker(
                    "Pull requests before Show more",
                    selection: Binding(get: { layout.visiblePullRequests }, set: { store.setVisiblePullRequests($0) })
                ) {
                    ForEach([3, 5, 10], id: \.self) { count in Text(verbatim: "\(count)").tag(count) }
                    Text("All").tag(0)
                    if ![0, 3, 5, 10].contains(layout.visiblePullRequests) {
                        Text(verbatim: "\(layout.visiblePullRequests)").tag(layout.visiblePullRequests)
                    }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }.font(theme.font(size: 12))
            SettingsToggle(
                "Notes start collapsed",
                isOn: Binding(get: { layout.notesStartCollapsed }, set: { store.setNotesStartCollapsed($0) }))
            SettingsToggle(
                "Checklists in notes", identifier: "board.showsChecklists",
                isOn: Binding(get: { store.showsChecklists }, set: { store.setShowsChecklists($0) }))
            Text("Lines like - [ ] show a box to click. ⇧⌘L makes lines into items; ⇧⌘U ticks them.")
                .font(theme.font(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsToggle(
                "Secure notes", identifier: "board.secureNotes",
                isOn: Binding(get: { store.secureNotesEnabled }, set: { store.setSecureNotesEnabled($0) }))
            Text("A secure note hides its own text, such as a password, until you click it, and keeps that text in your Keychain instead of its file. Make one with the lock beside the Notes composer or File → New secure note…, or hide a note’s text with Make secure… in its ⋯ menu. Secure notes you already have stay either way.")
                .font(theme.font(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsToggle(
                "Hide note previews", identifier: "board.hidesNotePreviews",
                isOn: Binding(get: { store.hidesNotePreviews }, set: { store.setHidesNotePreviews($0) }))
            Text("Blurs folded notes on the board until the pointer rests on one, and leaves note text out of window titles and the menu bar.")
                .font(theme.font(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Organizations").font(theme.font(size: 11)).foregroundStyle(.secondary)
            Text("The GitHub organization or user each repository belongs to.")
                .font(theme.font(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingsToggle(
                "Group by organization", identifier: "board.groupByOwner",
                isOn: Binding(get: { layout.groupByOwner }, set: { store.setGroupByOwner($0) }))
            SettingsToggle(
                "Group by repository", identifier: "board.groupByRepository",
                isOn: Binding(get: { layout.groupByRepository }, set: { store.setGroupByRepository($0) }))
            HStack {
                Text("Organization order")
                Spacer()
                Picker(
                    "Organization order",
                    selection: Binding(get: { layout.ownerOrder }, set: { store.setOwnerOrder($0) })
                ) {
                    Text("A to Z").tag(BoardLayout.OwnerOrder.alphabetical)
                    Text("Most cards first").tag(BoardLayout.OwnerOrder.mostCards)
                }.pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityIdentifier("board.ownerOrder")
            }.font(theme.font(size: 12))
            SettingsToggle(
                "Always show organization filter", identifier: "board.alwaysShowOwnerControl",
                isOn: Binding(get: { layout.alwaysShowOwnerControl }, set: { store.setAlwaysShowOwnerControl($0) }))
            SettingsToggle(
                "Hide notes linked to hidden organizations", identifier: "board.hidesNotesForHiddenOwners",
                isOn: Binding(
                    get: { layout.hidesNotesForHiddenOwners }, set: { store.setHidesNotesForHiddenOwners($0) }))
            HStack {
                Text(
                    "Defaults: title shown; Needs you, Notes, Waiting, Watching, Merged; 3 pull requests per section; notes start collapsed; organizations A to Z and not grouped; the organization filter shows only when needed; it never hides notes."
                )
                .font(theme.font(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reset") { store.resetBoardLayout() }.disabled(layout == BoardLayout())
            }
            SettingsToggle(
                "Keep only selected organizations on disk", identifier: "board.keepsOnlySelectedOwners",
                isOn: Binding(
                    get: { store.base.keepsOnlySelectedOwners }, set: { store.setKeepsOnlySelectedOwners($0) }))
            Text("Leaves other organizations’ pull requests out of this profile’s files and backups. Pins are kept.")
                .font(theme.font(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Keep merged and closed")
                Spacer()
                Picker(
                    "Keep merged and closed",
                    selection: Binding(
                        get: { store.base.terminalCardKeepTime }, set: { store.setTerminalCardKeepTime($0) })
                ) {
                    Text("Don’t keep").tag(TerminalCardKeepTime.dontKeep)
                    Text("An hour").tag(TerminalCardKeepTime.hour)
                    Text("A day").tag(TerminalCardKeepTime.day)
                    Text("A week").tag(TerminalCardKeepTime.week)
                }.pickerStyle(.menu).labelsHidden().fixedSize().accessibilityIdentifier("board.terminalCardKeepTime")
            }.font(theme.font(size: 12))
            Text(
                "Unpinned merged and closed pull requests leave after this long; pinned ones stay. A shorter time removes them at once, and a longer one doesn’t bring them back. Notes stay."
            )
            .font(theme.font(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            // Only a profile among several can hide.
            if (profile.manager?.profiles.count ?? 1) > 1 {
                SettingsToggle(
                    "Keep always-on-top notes visible when hiding", identifier: "board.hideKeepsAlwaysOnTopNotes",
                    isOn: Binding(
                        get: { store.base.hideKeepsAlwaysOnTopNotes }, set: { store.setHideKeepsAlwaysOnTopNotes($0) }
                    ))
            }
        }
    }
}

/// Settings → Updates, which applies to every profile. Off until the person turns it on.
private struct UpdateSettingsView: View {
    let profile: ProfileHandle
    @Environment(\.stowTheme) private var theme

    var body: some View {
        let explanation =
            "Asks GitHub once a day whether a newer Stow is out, and again within the hour after a check fails. Nothing is downloaded."
        VStack(alignment: .leading, spacing: 10) {
            Text("Updates").font(theme.font(size: 14, weight: .semibold))
            SettingsToggle(
                "Check for updates", identifier: "updates.checksForUpdates",
                isOn: Binding(
                    get: { profile.manager?.updates.settings.checksForUpdates ?? false },
                    set: { checks in setChecksForUpdates(checks) }))
            Text((profile.manager?.profiles.count ?? 1) > 1 ? explanation + " Applies to every profile." : explanation)
                .font(theme.font(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem = profile.manager?.updates.problem {
                Text(problem).font(theme.font(size: 11)).foregroundStyle(.stowRed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func setChecksForUpdates(_ checks: Bool) {
        guard let updates = profile.manager?.updates else { return }
        Task { try? await updates.setChecksForUpdates(checks) }
    }
}

/// A setting's label on the left with its checkbox on the right, in line with the other Settings controls.
struct SettingsToggle: View {
    let title: String
    /// The checkbox's identifier for UI automation, when it has one.
    let identifier: String?
    @Binding var isOn: Bool

    init(_ title: String, identifier: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.identifier = identifier
        self._isOn = isOn
    }

    var body: some View {
        HStack {
            // The checkbox carries the label for VoiceOver; the visible text is a click target only.
            Text(title).accessibilityHidden(true)
            Spacer()
            let checkbox = Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.checkbox)
            if let identifier { checkbox.accessibilityIdentifier(identifier) } else { checkbox }
        }
        .contentShape(Rectangle())
        .onTapGesture { isOn.toggle() }
    }
}
