import Foundation
import StowExtensionSDK
import XCTest

@testable import StowCore

@MainActor
final class StateCompatibilityTests: XCTestCase {
    private func fixture() -> AppState {
        let reference = PullRequestReference(owner: "synthetic", repository: "compatibility", number: 27)
        let noteID = UUID(uuidString: "00000000-0000-0000-0000-000000000027")!
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        var state = AppState()
        state.notes = [
            .init(
                id: noteID, markdown: "Keep this synthetic note.", pullRequest: reference,
                createdAt: timestamp, updatedAt: timestamp)
        ]
        state.pins = [reference]
        state.extensionInstances = [
            .init(
                moduleID: "uninstalled.synthetic.module", slot: .noteAccessory, noteID: noteID,
                isEnabled: true, configurationVersion: 8,
                configuration: .object([
                    "futureSetting": .array([.string("keep"), .number(42), .bool(true), .null]),
                    "nested": .object(["unknown": .string("preserve")]),
                ]))
        ]
        return state
    }

    private func encode(_ state: AppState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(state)
    }

    private func decode(_ data: Data) throws -> AppState {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(AppState.self, from: data)
    }

    private func object(_ state: AppState) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: encode(state)) as? [String: Any])
    }

    func testOlderStateDecodesNewFieldsWithDefaults() throws {
        let original = fixture()
        var legacy = try object(original)
        let added = [
            "ownerSelection", "keepsOnlySelectedOwners", "hideKeepsAlwaysOnTopNotes", "hidesWhenSwitchingAway",
            "terminalCardKeepTime",
        ]
        for key in added {
            legacy.removeValue(forKey: key)
        }
        var layout = try XCTUnwrap(legacy["boardLayout"] as? [String: Any])
        for key in ["groupByOwner", "ownerOrder", "alwaysShowOwnerControl", "hidesNotesForHiddenOwners"] {
            layout.removeValue(forKey: key)
        }
        legacy["boardLayout"] = layout
        let decoded = try decode(JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(decoded.ownerSelection, OwnerSelection())
        XCTAssertTrue(decoded.ownerSelection.isAll)
        XCTAssertFalse(decoded.keepsOnlySelectedOwners)
        XCTAssertFalse(decoded.hideKeepsAlwaysOnTopNotes)
        XCTAssertTrue(decoded.hidesWhenSwitchingAway)
        XCTAssertEqual(decoded.terminalCardKeepTime, .day)
        XCTAssertEqual(decoded.boardLayout, BoardLayout())
        XCTAssertEqual(decoded, original)
    }

    func testKeepTimeDecodesLenientlyAndRoundTrips() throws {
        for keepTime in TerminalCardKeepTime.allCases {
            var state = fixture()
            state.terminalCardKeepTime = keepTime
            XCTAssertEqual(try decode(encode(state)).terminalCardKeepTime, keepTime)
        }
        XCTAssertEqual(
            TerminalCardKeepTime.allCases.map(\.rawValue), ["dontKeep", "hour", "day", "week"],
            "Saved names never change")
        let original = fixture()
        let damagedValues: [Any] = ["forever", "Day", "", 3_600, true, NSNull(), ["day"], ["value": "day"]]
        for value in damagedValues {
            var damaged = try object(original)
            damaged["terminalCardKeepTime"] = value
            let decoded = try decode(JSONSerialization.data(withJSONObject: damaged))
            XCTAssertEqual(decoded.terminalCardKeepTime, .day, "\(value)")
            XCTAssertEqual(decoded, original, "\(value)")
        }
    }

    /// A `state.json` as Stow 0.3.0 writes it, with every key it writes and no other.
    private static let version030Index = #"""
        {
          "metadata": {
            "appearance": {
              "backgroundOpacity": 1,
              "colorScheme": "dark",
              "colors": {
                "amber": "#D9A659", "background": "#0E0F11", "green": "#7DB38F", "muted": "#91969E",
                "note": "#1F2022", "red": "#E0736E", "surface": "#1B1C1F", "text": "#E8E8E6"
              },
              "editorFontSize": 13,
              "editorLineHeight": 1.3,
              "interfaceFontSize": 13,
              "name": "Stow",
              "schemaVersion": 1
            },
            "boardAlwaysOnTop": true,
            "boardLayout": {
              "alwaysShowOwnerControl": false, "groupByOwner": false, "hidesNotesForHiddenOwners": false,
              "notesStartCollapsed": true, "order": ["needsYou", "notes", "waiting"], "ownerOrder": "alphabetical",
              "showsTitle": true, "visiblePullRequests": 3
            },
            "collapsedSections": ["waiting"],
            "dismissedIDs": ["github.com/synthetic/compatibility/28"],
            "extensionInstances": [],
            "githubEnabled": true,
            "hideKeepsAlwaysOnTopNotes": false,
            "hidesWhenSwitchingAway": true,
            "keepsOnlySelectedOwners": false,
            "lastRefreshAt": "2023-11-14T22:13:20Z",
            "notes": [
              {
                "createdAt": "2023-11-14T22:13:20Z", "id": "00000000-0000-0000-0000-000000000027",
                "isAlwaysOnTop": true, "isDetached": false, "markdown": "",
                "pullRequest": {
                  "host": "github.com", "number": 27, "owner": "synthetic", "repository": "compatibility"
                },
                "updatedAt": "2023-11-14T22:13:20Z"
              }
            ],
            "ownerSelection": {"owners": []},
            "pins": [{"host": "github.com", "number": 27, "owner": "synthetic", "repository": "compatibility"}],
            "pullRequests": [
              {
                "authorLogin": "synthetic-viewer", "checksKnown": false, "fetchedAt": "2023-11-14T22:13:20Z",
                "isDraft": false, "isStale": true, "isUnavailable": false, "isViewerAuthor": true,
                "observedStateSince": "2023-11-14T22:13:20Z", "readinessIsComplete": false,
                "reference": {"host": "github.com", "number": 27, "owner": "synthetic", "repository": "compatibility"},
                "state": "MERGED", "terminalObservedAt": "2023-11-14T22:13:20Z", "title": "Synthetic merged change",
                "updatedAt": "2023-11-14T22:13:20Z"
              }
            ],
            "schemaVersion": 1,
            "viewerLogin": "synthetic-viewer"
          },
          "notesDirectoryName": "notes",
          "schemaVersion": 2
        }
        """#

    func testA030StateFileLoadsAndItsFirstSaveWritesSchemaTwoAfterABackup() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StowCompatibilityTests-\(UUID().uuidString)", isDirectory: true)
        let notes = directory.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        let original = Data(Self.version030Index.utf8)
        try original.write(to: url)
        try Data("Keep this synthetic note.".utf8).write(
            to: notes.appendingPathComponent("00000000-0000-0000-0000-000000000027.md"))
        func backups() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter {
                $0.lastPathComponent.hasPrefix("state.json.schema1-") && $0.lastPathComponent.hasSuffix(".backup")
            }
        }

        let repository = StateRepository(url: url)
        let state = try await repository.load()
        XCTAssertEqual(state.schemaVersion, 2)
        XCTAssertEqual(state.terminalCardKeepTime, .day)
        XCTAssertEqual(state.notes.map(\.markdown), ["Keep this synthetic note."])
        XCTAssertEqual(state.pullRequests.map(\.state), ["MERGED"])
        XCTAssertEqual(state.viewerLogin, "synthetic-viewer")
        XCTAssertEqual(state.pins.map(\.number), [27])
        XCTAssertEqual(state.dismissedIDs, ["github.com/synthetic/compatibility/28"])
        XCTAssertEqual(state.lastRefreshAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(try Data(contentsOf: url), original, "Loading changes nothing")
        try await repository.save(state)

        // The schema 1 file is kept beside the index, byte for byte.
        XCTAssertEqual(try backups().count, 1)
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(try backups().first)), original)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let metadata = try XCTUnwrap(written["metadata"] as? [String: Any])
        XCTAssertEqual(metadata["schemaVersion"] as? Int, 2)
        for key in ["pins", "dismissedIDs", "pullRequests", "viewerLogin", "lastRefreshAt"] {
            XCTAssertNil(metadata[key], "\(key) moves to the module keys")
        }
        let modules = try XCTUnwrap(metadata["modules"] as? [String: Any])
        let github = try XCTUnwrap(modules["org.stow.github"] as? [String: Any])
        XCTAssertEqual((github["identity"] as? [String: Any])?["account"] as? String, "synthetic-viewer")
        XCTAssertNotNil(github["state"] as? [String: Any])
        XCTAssertNotNil(metadata["itemPins"] as? [Any])
        XCTAssertNotNil(metadata["itemDismissals"] as? [Any])

        // The new file reads back the same state, and later saves make no further backup.
        let reloaded = try await StateRepository(url: url).load()
        XCTAssertEqual(reloaded, state)
        try await repository.save(state)
        XCTAssertEqual(try backups().count, 1)

        // Putting the backup back restores the schema 1 file older versions read.
        try FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: try XCTUnwrap(try backups().first), to: url)
        let restored = try await StateRepository(url: url).load()
        XCTAssertEqual(restored, state)
    }

    /// The index's name leaves no room for the longer one of its backup.
    func testWithoutABackupASchemaOneIndexStays() async throws {
        let url = try schemaOneIndex(named: String(repeating: "s", count: 210) + ".json")
        let repository = StateRepository(url: url)
        let state = try await repository.load()
        do {
            try await repository.save(state)
            XCTFail("Nothing is saved without the backup")
        } catch { XCTAssertEqual(error as? StateError, .unwritable) }
        XCTAssertEqual(try Data(contentsOf: url), Data(Self.version030Index.utf8))
    }

    func testRetriedSavesMakeOneBackupAndKeepAnEarlierOne() async throws {
        let url = try schemaOneIndex(named: "state.json")
        func backups() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.contains(".schema1-") }
        }
        let repository = StateRepository(url: url)
        let state = try await repository.load()
        // A locked index lets the backup be made and refuses the new index.
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }
        for _ in 0..<2 { try? await repository.save(state) }
        XCTAssertEqual(try backups().count, 1)
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
        try await repository.save(state)
        XCTAssertEqual(try backups().count, 1)

        // Going back to an older version and updating again keeps both old indexes.
        let first = try XCTUnwrap(try backups().first)
        try Data((Self.version030Index + "\n").utf8).write(to: url)
        let again = StateRepository(url: url)
        try await again.save(try await again.load())
        XCTAssertEqual(try backups().count, 2)
        XCTAssertEqual(try Data(contentsOf: first), Data(Self.version030Index.utf8))
    }

    /// A temporary data folder whose index is `version030Index`, with its note.
    private func schemaOneIndex(named name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StowCompatibilityTests-\(UUID().uuidString)", isDirectory: true)
        let notes = directory.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        try Data("Keep this synthetic note.".utf8).write(
            to: notes.appendingPathComponent("00000000-0000-0000-0000-000000000027.md"))
        let url = directory.appendingPathComponent(name)
        try Data(Self.version030Index.utf8).write(to: url)
        return url
    }

    func testANewerStateIsPreservedInsteadOfOverwritten() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StowCompatibilityTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("notes", isDirectory: true), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.version030Index.utf8)) as? [String: Any])
        var metadata = try XCTUnwrap(index["metadata"] as? [String: Any])
        metadata["schemaVersion"] = AppState.currentVersion + 1
        // A newer version may keep its notes under another key.
        metadata["notes"] = nil
        index["metadata"] = metadata
        let newer = try JSONSerialization.data(withJSONObject: index)
        try newer.write(to: url)
        let repository = StateRepository(url: url)
        do {
            _ = try await repository.load()
            XCTFail("A newer state isn't read")
        } catch { XCTAssertEqual(error as? StateError, .unsupportedVersion(AppState.currentVersion + 1)) }
        do {
            try await repository.save(AppState())
            XCTFail("A newer state isn't overwritten")
        } catch { XCTAssertEqual(error as? StateError, .recoveryRequired) }
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    func testOtherModulesDataRoundTripsAndADamagedGitHubPinRejectsTheState() throws {
        var saved = try object(fixture())
        saved["modules"] = [
            "org.stow.github": ["state": ["version": 1, "data": ["pullRequests": []]]],
            "org.example.future": ["state": ["version": 3, "data": ["kept": true]]],
        ]
        saved["itemPins"] = [["moduleID": "org.example.future", "itemID": "item-1"]]
        saved["itemDismissals"] = [["moduleID": "org.example.future", "itemID": "item-2"]]
        let decoded = try decode(JSONSerialization.data(withJSONObject: saved))
        let again = try XCTUnwrap(JSONSerialization.jsonObject(with: encode(decoded)) as? [String: Any])
        let modules = try XCTUnwrap(again["modules"] as? [String: Any])
        XCTAssertEqual(
            ((modules["org.example.future"] as? [String: Any])?["state"] as? [String: Any])?["version"] as? Int, 3)
        XCTAssertEqual((again["itemPins"] as? [[String: Any]])?.first?["itemID"] as? String, "item-1")
        XCTAssertEqual((again["itemDismissals"] as? [[String: Any]])?.first?["itemID"] as? String, "item-2")

        saved["itemPins"] = [["moduleID": "org.stow.github", "itemID": "github.com/acme/app/1"]]
        XCTAssertThrowsError(
            try decode(JSONSerialization.data(withJSONObject: saved)), "A GitHub pin without its pull request")
    }

    func testEverySavedValueSurvivesASchemaTwoRoundTrip() async throws {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var state = fixture()
        state.dismissedIDs = ["github.com/acme/app/2"]
        state.pullRequests = [PullRequestSnapshot(reference: state.pins[0], title: "Synthetic", fetchedAt: date)]
        state.pullRequests[0].observedStateSince = date
        state.boardAlwaysOnTop = false
        state.githubEnabled = false
        state.viewerLogin = "synthetic"
        state.lastRefreshAt = date
        state.appearance.editorFontSize = 15
        state.appearance.moduleColors = ["org.example.module": ModuleColors(panel: "#102030", cards: "#203040")]
        state.collapsedSections = ["waiting"]
        state.boardLayout.showsModulePanels = true
        state.boardLayout.showsModuleIcons = true
        state.ownerSelection = OwnerSelection(["synthetic"])
        state.keepsOnlySelectedOwners = true
        state.terminalCardKeepTime = .week
        state.hideKeepsAlwaysOnTopNotes = true
        state.hidesWhenSwitchingAway = false
        state.showsChecklists = false
        state.secureNotesEnabled = true
        state.hidesNotePreviews = true
        state.secretScope = UUID()
        state.keepsReviewedPullRequests = true
        state.reviewSeenAt = ["github.com/acme/app/1": date]
        state.expandedSections = ["merged"]
        state.moduleInstances = [ModuleInstanceState(moduleID: "org.stow.sample-cards", isEnabled: true)]
        state.moduleWindows = [
            "org.stow.sample-cards": ModuleWindow(isOpen: true, frame: WindowFrame(x: 5, y: 6, width: 300, height: 400))
        ]
        state.boardFrame = WindowFrame(x: 1, y: 2, width: 300, height: 400)
        state.ghExecutablePath = "/synthetic/gh"
        state.setSlot(
            ModuleSlot(
                pins: [ModulePin(itemID: "one", data: .object(["kept": .bool(true)])), ModulePin(itemID: "two")],
                dismissedItemIDs: ["three"], seenAt: ["one": date], identity: ModuleIdentity(account: "synthetic"),
                lastRefreshAt: date), of: "org.example.module")
        try state.setModuleState(
            ModuleState(version: 2, data: .array([.string("synthetic")])), of: "org.example.module")

        // A value added to the state has to be set above, so that this test sees whether it's saved.
        for (value, start) in zip(Mirror(reflecting: state).children, Mirror(reflecting: AppState()).children)
        where value.label != "schemaVersion" {
            XCTAssertNotEqual(String(describing: value.value), String(describing: start.value), value.label ?? "")
        }
        XCTAssertEqual(try decode(encode(state)), state)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StowCompatibilityTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        try await StateRepository(url: url).save(state)
        let loaded = try await StateRepository(url: url).load()
        XCTAssertEqual(loaded, state)
        let restored = try StowBackup.decode(StowBackup.encode(state))
        XCTAssertEqual(restored.slot(of: "org.example.module"), state.slot(of: "org.example.module"))
        XCTAssertEqual(
            try restored.moduleState(of: "org.example.module"), try state.moduleState(of: "org.example.module"))
    }

    func testWhatWasSeenInAModuleStaysSeen() throws {
        let seen = Date(timeIntervalSinceReferenceDate: 800_000_000.25)
        var state = AppState()
        state.setSlot(ModuleSlot(seenAt: ["one": seen]), of: "org.example.module")
        let read = try XCTUnwrap(decode(encode(state)).seenAt("one", of: "org.example.module"))
        XCTAssertGreaterThanOrEqual(read, seen)
        XCTAssertLessThanOrEqual(read.timeIntervalSince(seen), 1)
    }

    func testOwnerSelectionNormalizesAndIgnoresCase() throws {
        let selection = OwnerSelection(["acme", "Acme", "beta"])
        XCTAssertEqual(selection.owners, ["acme", "beta"])
        XCTAssertTrue(selection.contains("ACME"))
        XCTAssertFalse(selection.contains("gamma"))
        XCTAssertFalse(selection.isAll)
        XCTAssertEqual(OwnerSelection(["Zulu", "alpha", "ZULU"]).owners, ["alpha", "Zulu"])
        var state = AppState()
        state.ownerSelection = selection
        XCTAssertEqual(try decode(encode(state)).ownerSelection, selection)
        let loose = Data(#"{"owners":["Beta","beta","Acme"]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(OwnerSelection.self, from: loose).owners, ["Acme", "Beta"])
    }

    func testUntrustedOwnerPreferencesFallBackWithoutRejectingTheState() throws {
        var damaged = try object(fixture())
        var layout = try XCTUnwrap(damaged["boardLayout"] as? [String: Any])
        layout["ownerOrder"] = 5
        damaged["boardLayout"] = layout
        // Older logins can end in a hyphen or repeat one, and a managed user's login adds an underscore and a short
        // code. A name GitHub wouldn't accept today stays too, so damage narrows the selection instead of widening it.
        let owners: [Any] = [
            "acme", "", " ", "bad login", 5, NSNull(), ["acme"], "-edge", "a--b", "Other", "jo_acme", "old-login-",
            "zero\u{200B}width",
        ]
        damaged["ownerSelection"] = ["owners": owners]
        let decoded = try decode(JSONSerialization.data(withJSONObject: damaged))
        XCTAssertEqual(decoded.boardLayout.ownerOrder, .alphabetical)
        XCTAssertEqual(decoded.ownerSelection.owners, ["-edge", "a--b", "acme", "jo_acme", "old-login-", "Other"])
        XCTAssertEqual(decoded.notes, fixture().notes)
        let onlyUnusable = Data(#"{"owners":["", " ", 5, null]}"#.utf8)
        XCTAssertTrue(try JSONDecoder().decode(OwnerSelection.self, from: onlyUnusable).isAll)
        let onlyUnknown = Data(#"{"owners":["x y", "_"]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(OwnerSelection.self, from: onlyUnknown).owners, ["_"])
    }

    func testLoginValidation() {
        for valid in ["a", "acme-labs", "A1", "a-b-c", "a_b", String(repeating: "a", count: 39)] {
            XCTAssertTrue(OwnerSelection.isValidLogin(valid), valid)
        }
        let invalid = ["", "-acme", "acme-", "a--b", "_a", "a_", "a-_b", "a b", "caf\u{E9}", String(repeating: "a", count: 40)]
        for login in invalid { XCTAssertFalse(OwnerSelection.isValidLogin(login), login) }
    }

    func testEarlierVersionOneStateDefaultsOnlyNewPreferencesAndPreservesData() throws {
        let original = fixture()
        var legacy = try object(original)
        legacy.removeValue(forKey: "appearance")
        legacy.removeValue(forKey: "collapsedSections")
        let decoded = try decode(JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(decoded.notes, original.notes)
        XCTAssertEqual(decoded.pins, original.pins)
        XCTAssertEqual(decoded.extensionInstances, original.extensionInstances)
        XCTAssertEqual(decoded.appearance, .default)
        XCTAssertTrue(decoded.collapsedSections.isEmpty)
        XCTAssertEqual(decoded, original)
    }

    func testUnknownSectionIDsAndUninstalledModuleConfigurationRoundTrip() throws {
        var original = fixture()
        original.collapsedSections = ["needsYou", "waiting", "future.extension.section"]
        original.appearance = .paper
        let decoded = try decode(encode(original))
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.collapsedSections, ["needsYou", "waiting", "future.extension.section"])
        XCTAssertEqual(decoded.extensionInstances, original.extensionInstances)
    }

    func testInvalidNewPreferenceTypesThrowInsteadOfDiscardingNotes() throws {
        let malformed: [(String, Any)] = [
            ("appearance", "not-an-appearance-object"),
            ("appearance", ["schemaVersion": "not-a-version"]),
            ("collapsedSections", 42),
            ("collapsedSections", ["waiting", 42]),
        ]
        for (key, invalidValue) in malformed {
            var damaged = try object(fixture())
            damaged[key] = invalidValue
            let bytes = try JSONSerialization.data(withJSONObject: damaged)
            XCTAssertThrowsError(try decode(bytes), "Invalid \(key) must reject the whole state")
        }
    }

    func testInvalidPreferencesMakeRepositoryPreserveOriginalAndRefuseOverwrite() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("StowCompatibilityTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        var damaged = try object(fixture())
        damaged["collapsedSections"] = "invalid-type"
        let original = try JSONSerialization.data(withJSONObject: damaged)
        try original.write(to: url)
        let repository = StateRepository(url: url)
        do {
            _ = try await repository.load()
            XCTFail("Expected corrupt state")
        } catch { XCTAssertEqual(error as? StateError, .corrupt) }
        do {
            try await repository.save(AppState())
            XCTFail("Expected preserved corrupt state")
        } catch { XCTAssertEqual(error as? StateError, .recoveryRequired) }
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testTruncatedLegacyStateCannotSilentlyDecodeToEmptyNotes() throws {
        XCTAssertThrowsError(try decode(Data(#"{"schemaVersion":1}"#.utf8)))
        XCTAssertThrowsError(try decode(Data(#"{"schemaVersion":2}"#.utf8)))
        var legacy = fixture()
        legacy.schemaVersion = 1
        for requiredKey in ["notes", "githubEnabled", "extensionInstances"] {
            var damaged = try object(fixture())
            damaged.removeValue(forKey: requiredKey)
            XCTAssertThrowsError(
                try decode(JSONSerialization.data(withJSONObject: damaged)), "Schema 2 still requires \(requiredKey)")
        }
        for requiredKey in ["notes", "pins", "dismissedIDs", "pullRequests", "githubEnabled", "extensionInstances"] {
            var damaged = try object(legacy)
            damaged.removeValue(forKey: requiredKey)
            XCTAssertThrowsError(
                try decode(JSONSerialization.data(withJSONObject: damaged)),
                "Historically required field \(requiredKey) must remain required")
        }
    }
}
