import Foundation
import StowExtensionSDK
import Testing

@testable import StowCore

@Suite struct SettingsConfigTests {
    private let module = SettingsConfig.Module(
        id: "org.example.readings", name: "Readings",
        settings: [
            ModuleSettingSpec(id: "count", title: "Cards", kind: .number(range: 0...20, default: 3)),
            ModuleSettingSpec(id: "unit", title: "Unit", kind: .choice(options: ["metric", "imperial"], default: "metric")),
            ModuleSettingSpec(id: "compact", title: "Compact", kind: .toggle(default: false)),
            ModuleSettingSpec(id: "tool", title: "Tool", kind: .path),
        ])

    /// Settings as they start, with this Mac's and a module's.
    private var start: SettingsConfig {
        var config = SettingsConfig()
        config.mac = .init()
        config.modules = [module]
        return config
    }

    /// Every setting changed.
    private func changed() throws -> SettingsConfig {
        var config = start
        config.mac?.showsMenuBarItem = true
        config.mac?.quickNoteShortcut = ShortcutName("option+command+N")
        config.mac?.alwaysShowsProfileName = true
        config.appearance = .paper
        config.appearance.editorFontSize = 15
        config.appearance.moduleColors = ["org.example.readings": ModuleColors(panel: "#102030")]
        config.boardLayout = BoardLayout(
            order: [.notes, .merged, .needsYou, .watching, .waiting], visiblePullRequests: 0, notesStartCollapsed: false,
            showsTitle: false)
        config.boardLayout.grouping = .repository
        config.boardLayout.showsModulePanels = true
        config.boardLayout.showsModuleIcons = true
        config.boardLayout.ownerOrder = .mostCards
        config.boardLayout.alwaysShowOwnerControl = true
        config.boardLayout.hidesNotesForHiddenOwners = true
        config.showsChecklists = false
        config.secureNotesEnabled = true
        config.hidesNotePreviews = true
        config.hidesWhenSwitchingAway = false
        config.hideKeepsAlwaysOnTopNotes = true
        config.terminalCardKeepTime = .week
        config.keepsOnlySelectedOwners = true
        config.modules[0].values = ["count": .number(7), "unit": .string("imperial"), "compact": .bool(true)]
        return config
    }

    @Test func everySettingRoundTrips() throws {
        let changed = try changed()
        // A setting added here has to be changed above, so that this test sees whether it's written.
        func expectChanges(_ value: Any, _ other: Any, except skipped: Set<String> = []) {
            for (new, old) in zip(Mirror(reflecting: value).children, Mirror(reflecting: other).children)
            where !skipped.contains(new.label ?? "") {
                #expect(String(describing: new.value) != String(describing: old.value), "\(new.label ?? "")")
            }
        }
        expectChanges(changed, start)
        // Grouping is by organization or by repository, never both.
        expectChanges(changed.boardLayout, BoardLayout(), except: ["groupByOwner"])

        var read = start
        #expect(try read.apply(changed.encoded()) == [])
        #expect(read == changed)
        var back = changed
        try back.apply(start.encoded())
        back.modules[0].values = [:]
        #expect(back == start)
    }

    /// What the text leaves out is listed here, so a value added to the state is either shared or left out on purpose.
    @Test func everyValueOfAProfileIsSharedOrLeftOutOnPurpose() {
        let leftOut: Set = [
            // Notes, cards, accounts, and where windows are.
            "schemaVersion", "notes", "pins", "dismissedIDs", "pullRequests", "viewerLogin", "lastRefreshAt",
            "storedReviewSeenAt", "otherModules", "secretScope", "ownerSelection", "boardFrame", "boardAlwaysOnTop",
            "storedModuleWindows", "collapsedSections", "storedExpandedSections",
            // What only the person at this Mac turns on or chooses. Module settings are read from the modules.
            "githubEnabled", "ghExecutablePath", "storedKeepsReviewedPullRequests", "extensionInstances",
            "storedModuleInstances",
        ]
        let shared: Set = [
            "appearance", "boardLayout", "storedShowsChecklists", "storedSecureNotesEnabled", "storedHidesNotePreviews",
            "hidesWhenSwitchingAway", "hideKeepsAlwaysOnTopNotes", "terminalCardKeepTime", "keepsOnlySelectedOwners",
        ]
        let values = Set(Mirror(reflecting: AppState()).children.compactMap(\.label))
        #expect(values == leftOut.union(shared))
    }

    @Test func privateValuesAreNeverWritten() throws {
        let secret = "synthetic-private"
        var state = AppState()
        state.notes = [Note(markdown: secret, secure: SecureNote(title: secret))]
        state.viewerLogin = secret
        state.ghExecutablePath = "/\(secret)/gh"
        state.pins = [PullRequestReference(owner: secret, repository: secret, number: 1)]
        state.pullRequests = [PullRequestSnapshot(reference: state.pins[0], title: secret)]
        state.ownerSelection = OwnerSelection([secret])
        state.dismissedIDs = [secret]
        var config = SettingsConfig(state)
        config.modules = [module]
        config.modules[0].values["tool"] = .string("/\(secret)/tool")
        let text = try config.encoded()
        #expect(!text.contains(secret))
        #expect(!text.contains("tool"))
        #expect(!text.contains("menu-bar-item"), "Without this Mac's settings there is no line for them")
    }

    @Test func aSettingLeftOutStays() throws {
        var config = try changed()
        var expected = config
        expected.boardLayout.showsTitle = true
        try config.apply("# Only one\nboard-title = true\n")
        #expect(config == expected)
    }

    @Test func changesNameWhatDiffers() throws {
        var config = start
        #expect(config.changes(from: start) == [])
        try config.apply("preset = paper\nchecklists = false\nboard-title = true\nmodule.org.example.readings.count = 4")
        #expect(config.changes(from: start) == ["Checklists in notes: off", "Readings → Cards: 4", "Theme"])
    }

    @Test func turningOffPrivacySettingsIsNamed() throws {
        var config = start
        config.hidesNotePreviews = true
        config.keepsOnlySelectedOwners = true
        let before = config
        #expect(start.privacyTurnedOff(from: start) == [])
        try config.apply(start.encoded())
        #expect(
            config.privacyTurnedOff(from: before)
                == ["Hide note previews", "Keep only selected organizations on disk"])
        #expect(before.privacyTurnedOff(from: start) == [])
    }

    @Test func aThemeConfigReplacesOnlyTheTheme() throws {
        var config = try changed()
        var expected = config
        expected.appearance = .graphite
        try config.apply("preset = graphite\n")
        #expect(config == expected)
    }

    @Test func settingsThatAreNotInThisStowAreSkipped() throws {
        var config = start
        #expect(
            try config.apply(
                "module.org.example.other.count = 4\nmodule.org.example.readings.count = 4\nlater-setting = 1\ngithub = true\ngh-location = /synthetic/gh"
            ) == ["module.org.example.other.count", "later-setting", "github", "gh-location"])
        var expected = start
        expected.modules[0].values = ["count": .number(4)]
        #expect(config == expected)
    }

    @Test func aNumberWithoutAnIntegerIsWritten() {
        #expect(ConfigEntry.number(7) == "7")
        #expect(ConfigEntry.number(1.3) == "1.3")
        #expect(!ConfigEntry.number(Double(Int.max)).isEmpty)
    }

    @Test(arguments: ["name", "font-family", "ui-font-family"])
    func aNameOfManyCombiningMarksIsRefused(key: String) throws {
        let long = "a" + String(repeating: "\u{301}", count: 1000)
        let error = #expect(throws: AppearanceConfigError.self) {
            try AppearanceSettings.decodeConfig("\(key) = \(long)")
        }
        #expect(error == .tooManyMarks)
        #expect(throws: AppearanceConfigError.self) { try ThemeConfigTransfer.decode(Data("{\"\(long)\": 1}".utf8)) }
        var theme = AppearanceSettings.paper
        theme.name = long
        #expect(throws: AppearanceError.self) { try AppearanceSettings.decodeTheme(theme.encodedTheme()) }
    }

    @Test(arguments: ["name", "font-family", "ui-font-family"])
    func aLongNameIsRefused(key: String) {
        let error = #expect(throws: AppearanceConfigError.self) {
            try AppearanceSettings.decodeConfig("\(key) = \(String(repeating: "a", count: 1001))")
        }
        #expect(error?.localizedDescription == "Line 1: ‘\(key)’ is too long.")
    }

    @Test(arguments: ["Two\u{2028}lines", "Two\u{2029}lines"])
    func aNameWithALineBreakRoundTrips(name: String) throws {
        var theme = AppearanceSettings.paper
        theme.name = name
        #expect(try AppearanceSettings.decodeConfig(theme.encodedConfig()) == theme)
    }

    @Test(arguments: [
        ("board-title = maybe", "Line 1: ‘board-title’ takes true or false, not ‘maybe’."),
        ("\ncards-before-show-more = 0", "Line 2: ‘cards-before-show-more’ takes 1 to 100, or all, not ‘0’."),
        ("cards-before-show-more = 101", "Line 1: ‘cards-before-show-more’ takes 1 to 100, or all, not ‘101’."),
        (
            "keep-finished-pull-requests = month",
            "Line 1: ‘keep-finished-pull-requests’ takes no, hour, day, or week, not ‘month’."
        ),
        ("module.org.example.readings.count = 21", "Line 1: ‘module.org.example.readings.count’ takes 0 to 20, not ‘21’."),
        ("board-title = true\nboard-title = false", "Line 2: ‘board-title’ appears more than once."),
    ])
    func aMistakeChangesNothing(text: String, message: String) throws {
        var config = try changed()
        let before = config
        let error = #expect(throws: AppearanceConfigError.self) { try config.apply("\(text)\nchecklists = true") }
        #expect(error?.localizedDescription == message)
        #expect(config == before)
    }

    @Test(arguments: [
        "section-order = notes", "section-order = notes, notes, needs-you, waiting, watching",
        "section-order = notes, merged, needs-you, waiting, watching, other", "quick-note-shortcut = N",
        "quick-note-shortcut = command+", "module.org.example.readings.unit = nautical", "background = blue",
    ])
    func aValueThatDoesNotFitIsRefused(text: String) {
        var config = start
        #expect(throws: AppearanceConfigError.self) { try config.apply(text) }
        #expect(config == start)
    }

    @Test(arguments: ["option+command+N", "control+shift+Space", "command++", "command+←"])
    func shortcutsReadAsWritten(text: String) throws {
        #expect(try #require(ShortcutName(text)).text == text)
    }

    @Test func aShortcutTakesAnyOrderAndCase() throws {
        #expect(try #require(ShortcutName("Command+Option+n")).text == "option+command+N")
    }
}
