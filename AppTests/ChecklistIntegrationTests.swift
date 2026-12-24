import AppKit
import StowCore
import SwiftUI
import XCTest

@testable import Stow

@MainActor
final class ChecklistIntegrationTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testAClickOnABoxTicksItThroughTheEditAndUndoes() async throws {
        let store = AppStore(stateURL: root.appendingPathComponent("state.json"))
        store.setShowsChecklists(true)
        let id = store.addNote("Groceries\n- [ ] Milk\n- [x] Bread")
        let model = try XCTUnwrap(store.note(id))
        let (window, editor) = try await hostedNote(store: store, model: model)
        defer { window.close() }

        XCTAssertTrue(try click(editor, on: "[ ]"))
        XCTAssertEqual(model.markdown, "Groceries\n- [x] Milk\n- [x] Bread")
        XCTAssertEqual(store.snapshot().notes.first { $0.id == id }?.markdown, model.markdown)
        XCTAssertFalse(try click(editor, on: "Bread"), "A click on an item's text places the caret as usual")

        let undo = try XCTUnwrap(editor.undoManager)
        undo.undo()
        let undone = await waitUntil(window) { model.markdown == "Groceries\n- [ ] Milk\n- [x] Bread" }
        XCTAssertTrue(undone, "Undo reached the note")
        let box = editor.textStorage?.attribute(.checklistBox, at: 12, effectiveRange: nil) as? NSNumber
        XCTAssertEqual(box?.boolValue, false, "Undo restyled the box")
        undo.redo()
        let redone = await waitUntil(window) { model.markdown == "Groceries\n- [x] Milk\n- [x] Bread" }
        XCTAssertTrue(redone, "Redo reached the note")
    }

    func testTheSwitchOffLeavesNotesStyledAsBefore() async throws {
        let store = AppStore(stateURL: root.appendingPathComponent("state.json"))
        XCTAssertTrue(store.showsChecklists, "Checklists start on")
        store.setShowsChecklists(false)
        let id = store.addNote("Groceries\n- [ ] Milk\n- [x] Bread\n- plain")
        let model = try XCTUnwrap(store.note(id))
        let (window, editor) = try await hostedNote(store: store, model: model)
        defer { window.close() }
        let before = signature(editor)
        XCTAssertFalse(before.contains("box"))

        store.setShowsChecklists(true)
        let settled1 = await waitUntil(window) { self.signature(editor).contains("box") }
        XCTAssertTrue(settled1)
        XCTAssertNotEqual(signature(editor), before)
        XCTAssertTrue(try click(editor, on: "[ ]"))
        XCTAssertEqual(model.markdown, "Groceries\n- [x] Milk\n- [x] Bread\n- plain")
        editor.undoManager?.undo()
        let undone = await waitUntil(window) { model.markdown == "Groceries\n- [ ] Milk\n- [x] Bread\n- plain" }
        XCTAssertTrue(undone)

        store.setShowsChecklists(false)
        let settled2 = await waitUntil(window) { self.signature(editor) == before }
        XCTAssertTrue(settled2)
        XCTAssertFalse(try click(editor, on: "[ ]"), "With the switch off, the brackets are only text")
        XCTAssertEqual(model.markdown, "Groceries\n- [ ] Milk\n- [x] Bread\n- plain")
    }

    func testReturnContinuesAndEndsAListAndTheCommandsEditLines() async throws {
        let store = AppStore(stateURL: root.appendingPathComponent("state.json"))
        store.setShowsChecklists(true)
        let id = store.addNote("- [ ] Milk")
        let model = try XCTUnwrap(store.note(id))
        let (window, editor) = try await hostedNote(store: store, model: model)
        defer { window.close() }
        window.makeFirstResponder(editor)

        editor.setSelectedRange(NSRange(location: 10, length: 0))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(model.markdown, "- [ ] Milk\n- [ ] ")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(model.markdown, "- [ ] Milk\n", "Return on an empty item ends the list")
        editor.insertText("Eggs", replacementRange: editor.selectedRange())

        let checklist = NSMenuItem(
            title: "Checklist", action: #selector(NoteTextView.toggleChecklist(_:)), keyEquivalent: "")
        XCTAssertTrue(editor.validateUserInterfaceItem(checklist))
        editor.toggleChecklist(nil)
        XCTAssertEqual(model.markdown, "- [ ] Milk\n- [ ] Eggs")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 21, length: 0), "The caret stays at the end")
        editor.setSelectedRange(NSRange(location: 0, length: 21))
        editor.toggleChecked(nil)
        XCTAssertEqual(model.markdown, "- [x] Milk\n- [x] Eggs")
        editor.toggleChecked(nil)
        XCTAssertEqual(model.markdown, "- [ ] Milk\n- [ ] Eggs", "With every item ticked, the command clears them")

        store.setShowsChecklists(false)
        let settled3 = await waitUntil(window) { !editor.showsChecklists }
        XCTAssertTrue(settled3)
        XCTAssertFalse(editor.validateUserInterfaceItem(checklist))
        editor.setSelectedRange(NSRange(location: 21, length: 0))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(
            model.markdown, "- [ ] Milk\n- [ ] Eggs\n- [ ] ", "With the switch off, Return still continues the list")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        editor.insertText("1. One", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(model.markdown, "- [ ] Milk\n- [ ] Eggs\n1. One\n2. ", "Numbers count up")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        editor.insertText("- Bread", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(model.markdown, "- [ ] Milk\n- [ ] Eggs\n1. One\n- Bread\n- ")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(
            model.markdown, "- [ ] Milk\n- [ ] Eggs\n1. One\n- Bread\n\n", "Outside a list, Return breaks the line")
    }

    func testKeysTypeListsAndBoxesAsInTheApp() async throws {
        let store = AppStore(stateURL: root.appendingPathComponent("state.json"))
        let id = store.addNote("")
        let model = try XCTUnwrap(store.note(id))
        let (window, editor) = try await hostedNote(store: store, model: model)
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)

        try type("- Milk", into: editor)
        XCTAssertEqual(model.markdown, "- Milk", "Key presses reach the note")
        try type("\r", into: editor)
        XCTAssertEqual(model.markdown, "- Milk\n- ", "Return starts the next bullet")
        try type("[] Eggs\r", into: editor)
        XCTAssertEqual(model.markdown, "- Milk\n- [ ] Eggs\n- [ ] ", "A box gets its space; a typed one is dropped")
        try type("\r* Tea\r", into: editor)
        XCTAssertEqual(model.markdown, "- Milk\n- [ ] Eggs\n* Tea\n* ", "Return ends a list on an empty item")
    }

    func testReturnOnABulletTypedOnItsOwnStartsTheNextOne() async throws {
        let store = AppStore(stateURL: root.appendingPathComponent("state.json"))
        let id = store.addNote("Groceries\n")
        let model = try XCTUnwrap(store.note(id))
        let (window, editor) = try await hostedNote(store: store, model: model)
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: 10, length: 0))

        try type("- \r", into: editor)
        XCTAssertEqual(model.markdown, "Groceries\n- \n- ", "The typed bullet stays and the next one starts")
        try type("\r", into: editor)
        XCTAssertEqual(model.markdown, "Groceries\n- \n", "A second empty bullet ends the list")
        try type("\r[]\r", into: editor)
        XCTAssertEqual(model.markdown, "Groceries\n- \n\n- [ ] \n- [ ] ", "The same goes for boxes")
    }

    func testReturnDropsAnInlinePredictionAndContinuesTheList() async throws {
        let store = AppStore(stateURL: root.appendingPathComponent("state.json"))
        let id = store.addNote("- Milk")
        let model = try XCTUnwrap(store.note(id))
        let (window, editor) = try await hostedNote(store: store, model: model)
        defer { window.close() }
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: 6, length: 0))

        // Inline predictions arrive as marked text after the caret.
        editor.setMarkedText(
            " and eggs", selectedRange: NSRange(location: 0, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(editor.string, "- Milk\n- ")
        XCTAssertEqual(model.markdown, "- Milk\n- ")
    }

    func testTheSwitchIsSavedWithTheProfile() {
        let store = AppStore(stateURL: root.appendingPathComponent("state.json"))
        XCTAssertTrue(store.snapshot().showsChecklists)
        store.setShowsChecklists(false)
        XCTAssertFalse(store.snapshot().showsChecklists)
        XCTAssertTrue(store.base.showsChecklists, "The store's own copy is the one saved")
        var state = store.snapshot()
        state.showsChecklists = true
        store.adopt(state)
        XCTAssertTrue(store.showsChecklists)
    }

    /// Hosts a board note for `model` and finds its text view once the note has laid out.
    private func hostedNote(store: AppStore, model: NoteModel) async throws -> (NSWindow, NoteTextView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 400), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: NoteView(store: store, note: model).themed(by: store.theme))
        window.contentView = host
        window.orderFront(nil)
        var editor: NoteTextView?
        _ = await waitUntil(window) {
            editor = self.textViews(in: host).first
            return editor?.textLayoutManager != nil && editor?.string == model.markdown
        }
        return (window, try XCTUnwrap(editor))
    }

    /// Presses a key for each character of `text`, Return for `\r`, as the keyboard does.
    private func type(_ text: String, into editor: NoteTextView) throws {
        for character in text {
            let key = String(character)
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: editor.window?.windowNumber ?? 0, context: nil, characters: key,
                    charactersIgnoringModifiers: key, isARepeat: false, keyCode: key == "\r" ? 36 : 0))
            editor.keyDown(with: event)
        }
    }

    /// A plain click on the first `text` in `editor`, sent only when it lands on a box. Returns whether it did.
    private func click(_ editor: NoteTextView, on text: String) throws -> Bool {
        let range = (editor.string as NSString).range(of: text)
        XCTAssertNotEqual(range.location, NSNotFound)
        let screen = editor.firstRect(forCharacterRange: range, actualRange: nil)
        let frame = editor.convert(editor.window?.convertFromScreen(screen) ?? .zero, from: nil)
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: editor.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: editor.window?.windowNumber ?? 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        // A click off a box would start text selection, which waits for the mouse to come up.
        guard editor.checklistBox(at: NSPoint(x: frame.midX, y: frame.midY)) != nil else { return false }
        editor.mouseDown(with: event)
        return true
    }

    /// Each character's font, color, strikethrough and box, so two stylings can be compared.
    private func signature(_ editor: NSTextView) -> String {
        guard let storage = editor.textStorage else { return "" }
        return (0..<storage.length).map { index in
            let attributes = storage.attributes(at: index, effectiveRange: nil)
            let font = (attributes[.font] as? NSFont).map { "\($0.fontName) \($0.pointSize)" } ?? "-"
            let color = (attributes[.foregroundColor] as? NSColor)?.description ?? "-"
            let strike = attributes[.strikethroughStyle].map { "\($0)" } ?? "-"
            let box = attributes[.checklistBox] == nil ? "" : "box"
            return [font, color, strike, box].joined(separator: "|")
        }.joined(separator: "\n")
    }

    private func textViews(in view: NSView) -> [NoteTextView] {
        view.subviews.flatMap { textViews(in: $0) } + [view].compactMap { $0 as? NoteTextView }
    }

    /// Lays out `window` and checks `predicate` every 20 ms for up to five seconds.
    private func waitUntil(_ window: NSWindow, _ predicate: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<250 {
            window.contentView?.layoutSubtreeIfNeeded()
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return predicate()
    }
}
