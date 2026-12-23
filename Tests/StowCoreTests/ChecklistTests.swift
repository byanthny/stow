import Foundation
import XCTest

@testable import StowCore

final class ChecklistTests: XCTestCase {
    private func applied(_ edit: Checklist.Edit?, to source: String) throws -> String {
        let edit = try XCTUnwrap(edit)
        return (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    func testItemsAreTaskListLinesOutsideFencedCode() {
        let source = """
            # Groceries
            - [ ] Milk
            * [x] Bread
              + [X] Eggs
            1. [ ] One
            2) [ ] Two
            - [ ]
            - [] Not a box
            -[ ] Not a list
            - [ ]Not spaced
            ```
            - [ ] In code
            ```
            """
        let items = Checklist.items(in: source)
        let text = source as NSString
        XCTAssertEqual(
            items.map { text.substring(with: $0.line) },
            ["- [ ] Milk", "* [x] Bread", "  + [X] Eggs", "1. [ ] One", "2) [ ] Two", "- [ ]"])
        XCTAssertEqual(items.map(\.isChecked), [false, true, true, false, false, false])
        XCTAssertEqual(items.map(\.isEmpty), [false, false, false, false, false, true])
        XCTAssertEqual(items.map { text.substring(with: $0.box) }, ["[ ]", "[x]", "[X]", "[ ]", "[ ]", "[ ]"])
        XCTAssertEqual(
            text.substring(from: items[0].textStart), "Milk" + text.substring(from: NSMaxRange(items[0].line)))
    }

    func testTheSwitchIsOnUnlessSavedOff() throws {
        let saved = try JSONEncoder().encode(AppState())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertNil(object["showsChecklists"], "On is the default, so it isn't written")
        func decoded(_ value: Any?) throws -> Bool {
            object["showsChecklists"] = value
            let data = try JSONSerialization.data(withJSONObject: object)
            return try JSONDecoder().decode(AppState.self, from: data).showsChecklists
        }
        XCTAssertTrue(try decoded(nil), "State from 0.6 and earlier gets checklists")
        XCTAssertTrue(try decoded(true))
        XCTAssertFalse(try decoded(false), "A saved off stays off")
        XCTAssertTrue(try decoded("yes"), "An unreadable value reads as on")

        var state = AppState()
        state.showsChecklists = false
        let off = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try JSONEncoder().encode(state)) as? [String: Any])
        XCTAssertEqual(off["showsChecklists"] as? Bool, false)
    }

    func testClosingABoxWritesAStandardItemWithItsSpace() throws {
        func typed(_ source: String) throws -> String {
            let location = (source as NSString).length
            return try applied(Checklist.typingEdit(in: source, at: location, typing: "]"), to: source)
        }
        XCTAssertEqual(try typed("["), "- [ ] ")
        XCTAssertEqual(try typed("[ "), "- [ ] ")
        XCTAssertEqual(try typed("-["), "- [ ] ")
        XCTAssertEqual(try typed("- ["), "- [ ] ")
        XCTAssertEqual(try typed("- [ "), "- [ ] ")
        XCTAssertEqual(try typed("  * [x"), "  * [x] ")
        XCTAssertEqual(try typed("Milk\n1.["), "Milk\n1. [ ] ")
        let edit = try XCTUnwrap(Checklist.typingEdit(in: "-[", at: 2, typing: "]"))
        XCTAssertEqual(edit.selection, NSRange(location: 6, length: 0), "The caret lands after the space")
        let before = try XCTUnwrap(Checklist.typingEdit(in: "-[ Milk", at: 2, typing: "]"))
        XCTAssertEqual(before.replacement, "- [ ]", "Text after the box keeps its own space")
        XCTAssertNil(Checklist.typingEdit(in: "Milk [", at: 6, typing: "]"), "Only at a line's start")
        XCTAssertNil(Checklist.typingEdit(in: "- [y", at: 4, typing: "]"))
        XCTAssertNil(Checklist.typingEdit(in: "- [", at: 3, typing: "x"))
        XCTAssertNil(Checklist.typingEdit(in: "```\n- [", at: 7, typing: "]"), "Fenced code stays as typed")
    }

    func testASpaceRightAfterAnItemsSpaceIsDropped() {
        let dropped = Checklist.typingEdit(in: "- [ ] ", at: 6, typing: " ")
        XCTAssertEqual(dropped?.replacement, "")
        XCTAssertEqual(dropped?.range, NSRange(location: 6, length: 0))
        XCTAssertNil(Checklist.typingEdit(in: "- [ ] Milk", at: 10, typing: " "))
        XCTAssertNotNil(Checklist.typingEdit(in: "- [ ] \nMilk", at: 6, typing: " "), "Later lines don't matter")
        XCTAssertNil(Checklist.typingEdit(in: "- [ ] x", at: 6, typing: " "), "Text after the caret keeps the space")
        XCTAssertNil(Checklist.typingEdit(in: "- ", at: 2, typing: " "))
    }

    func testProgressCountsTickedItems() {
        XCTAssertNil(Checklist.progress(in: "Plain note\n- a list"))
        let progress = Checklist.progress(in: "- [x] a\n- [ ] b\n- [X] c\n```\n- [x] code\n```")
        XCTAssertEqual(progress?.done, 2)
        XCTAssertEqual(progress?.total, 3)
    }

    func testReturnStartsTheNextItemAndEndsAnEmptyOne() {
        XCTAssertEqual(Checklist.returnAction(in: "- [ ] Milk", at: 10), .insert("\n- [ ] "))
        XCTAssertEqual(Checklist.returnAction(in: "  * [x] Bread", at: 13), .insert("\n  * [ ] "))
        XCTAssertEqual(Checklist.returnAction(in: "9. [ ] Nine", at: 11), .insert("\n10. [ ] "))
        XCTAssertEqual(Checklist.returnAction(in: "3)  [ ] Three", at: 13), .insert("\n4)  [ ] "))
        // In the middle of an item's text, the rest moves to the new item.
        XCTAssertEqual(Checklist.returnAction(in: "- [ ] Milk", at: 8), .insert("\n- [ ] "))
        XCTAssertEqual(
            Checklist.returnAction(in: "- [ ] Milk\n- [ ] ", at: 17), .end(NSRange(location: 11, length: 6)))
        XCTAssertNil(Checklist.returnAction(in: "- [ ] Milk", at: 3), "Before the text, Return breaks the line")
        XCTAssertNil(Checklist.returnAction(in: "- Milk", at: 6))
        XCTAssertNil(Checklist.returnAction(in: "```\n- [ ] Milk\n```", at: 14))
    }

    func testChecklistTurnsLinesIntoItemsAndBack() throws {
        let source = "Milk\n- Bread\n\n  Eggs\n2. Jam"
        let whole = NSRange(location: 0, length: (source as NSString).length)
        let items = try applied(Checklist.toggledLines(in: source, selection: whole), to: source)
        XCTAssertEqual(items, "- [ ] Milk\n- [ ] Bread\n\n  - [ ] Eggs\n2. [ ] Jam")
        let back = try applied(
            Checklist.toggledLines(in: items, selection: NSRange(location: 0, length: (items as NSString).length)),
            to: items)
        XCTAssertEqual(back, "- Milk\n- Bread\n\n  - Eggs\n2. Jam")
        // A mix of items and lines makes the rest items too.
        let mixed = "- [x] Done\nTodo"
        XCTAssertEqual(
            try applied(Checklist.toggledLines(in: mixed, selection: NSRange(location: 0, length: 15)), to: mixed),
            "- [x] Done\n- [ ] Todo")
    }

    func testChecklistOnAnEmptyLineStartsAnItemAndKeepsTheCaretAfterIt() throws {
        let edit = try XCTUnwrap(Checklist.toggledLines(in: "Milk\n", selection: NSRange(location: 5, length: 0)))
        XCTAssertEqual(try applied(edit, to: "Milk\n"), "Milk\n- [ ] ")
        XCTAssertEqual(edit.selection, NSRange(location: 11, length: 0))
        let caret = try XCTUnwrap(Checklist.toggledLines(in: "Milk", selection: NSRange(location: 2, length: 0)))
        XCTAssertEqual(caret.selection, NSRange(location: 8, length: 0), "The caret stays in the same word")
        XCTAssertNil(Checklist.toggledLines(in: "```\ncode\n```", selection: NSRange(location: 5, length: 0)))
        XCTAssertNil(
            Checklist.toggledLines(in: "```\ncode\n\nmore\n```", selection: NSRange(location: 9, length: 0)),
            "An empty line inside a fence stays code")
    }

    func testMarkAsCheckedTicksTouchedItemsThenClearsThem() throws {
        let source = "- [ ] a\n- [x] b\n- [ ] c"
        let first = NSRange(location: 0, length: 12)
        let ticked = try applied(Checklist.toggledChecks(in: source, selection: first), to: source)
        XCTAssertEqual(ticked, "- [x] a\n- [x] b\n- [ ] c")
        XCTAssertEqual(
            try applied(Checklist.toggledChecks(in: ticked, selection: first), to: ticked), "- [ ] a\n- [ ] b\n- [ ] c")
        XCTAssertNil(Checklist.toggledChecks(in: "No items", selection: NSRange(location: 0, length: 0)))
    }

    func testStylingMarksBoxesAndTickedTextOnlyWhenAsked() {
        let source = "Title\n- [x] Done thing\n- [ ] Open thing\n`- [ ] code`"
        let text = source as NSString
        XCTAssertFalse(
            MarkdownStyle.spans(in: source).contains {
                if case .checkbox = $0.kind { return true }
                return $0.kind == .checked
            })
        let spans = MarkdownStyle.spans(in: source, checklists: true)
        let boxes = spans.compactMap { span -> (String, Bool)? in
            guard case .checkbox(let checked) = span.kind else { return nil }
            return (text.substring(with: span.range), checked)
        }
        XCTAssertEqual(boxes.map(\.0), ["[x]", "[ ]"])
        XCTAssertEqual(boxes.map(\.1), [true, false])
        XCTAssertEqual(spans.filter { $0.kind == .checked }.map { text.substring(with: $0.range) }, ["Done thing"])
        let withoutChecklists = Set(MarkdownStyle.spans(in: source))
        XCTAssertTrue(withoutChecklists.isSubset(of: Set(spans)), "Checklists only add spans")
    }
}
