import Foundation
import XCTest

@testable import StowCore

final class MarkdownListTests: XCTestCase {
    func testReturnStartsTheNextBulletOrNumber() {
        XCTAssertEqual(MarkdownList.returnAction(in: "- Milk", at: 6), .insert("\n- "))
        XCTAssertEqual(MarkdownList.returnAction(in: "  * Bread", at: 9), .insert("\n  * "))
        XCTAssertEqual(MarkdownList.returnAction(in: "+\tEggs", at: 6), .insert("\n+\t"))
        XCTAssertEqual(MarkdownList.returnAction(in: "1. One", at: 6), .insert("\n2. "))
        XCTAssertEqual(MarkdownList.returnAction(in: "• Milk", at: 6), .insert("\n• "))
        XCTAssertEqual(MarkdownList.returnAction(in: "Steps\n9) Nine", at: 13), .insert("\n10) "))
        // In the middle of an item's text, the rest moves to the new item.
        XCTAssertEqual(MarkdownList.returnAction(in: "- Milk", at: 4), .insert("\n- "))
    }

    func testReturnOnAnEmptyItemEndsTheList() {
        XCTAssertEqual(MarkdownList.returnAction(in: "- Milk\n- ", at: 9), .end(NSRange(location: 7, length: 2)))
        XCTAssertEqual(MarkdownList.returnAction(in: "1. One\n  2.  ", at: 13), .end(NSRange(location: 7, length: 6)))
    }

    func testReturnOnAnEmptyItemOfItsOwnStartsTheNextOne() {
        XCTAssertEqual(MarkdownList.returnAction(in: "- ", at: 2), .insert("\n- "))
        XCTAssertEqual(MarkdownList.returnAction(in: "Groceries\n* ", at: 12), .insert("\n* "))
        XCTAssertEqual(MarkdownList.returnAction(in: "Steps\n\n1. ", at: 10), .insert("\n2. "))
        XCTAssertEqual(MarkdownList.returnAction(in: "- [ ] ", at: 6), .insert("\n- [ ] "))
        XCTAssertEqual(
            MarkdownList.returnAction(in: "- \n- ", at: 5), .end(NSRange(location: 3, length: 2)),
            "A second empty item in a row ends the list")
        XCTAssertEqual(
            MarkdownList.returnAction(in: "---\n- ", at: 6), .insert("\n- "), "A thematic break above isn't a list")
    }

    func testTaskItemsContinueWithAnEmptyBox() {
        XCTAssertEqual(MarkdownList.returnAction(in: "- [x] Milk", at: 10), .insert("\n- [ ] "))
        XCTAssertEqual(
            MarkdownList.returnAction(in: "- [ ] Milk\n- [ ] ", at: 17), .end(NSRange(location: 11, length: 6)))
        XCTAssertNil(
            MarkdownList.returnAction(in: "- [ ] Milk", at: 3), "Inside a task item's box, Return breaks the line")
    }

    func testOtherLinesBreakAsUsual() {
        XCTAssertNil(MarkdownList.returnAction(in: "Plain text", at: 10))
        XCTAssertNil(MarkdownList.returnAction(in: "-Milk", at: 5), "A marker needs a space after it")
        XCTAssertNil(MarkdownList.returnAction(in: "1.5 cups", at: 8))
        XCTAssertNil(MarkdownList.returnAction(in: "- Milk", at: 1), "Before the text, Return breaks the line")
        XCTAssertNil(MarkdownList.returnAction(in: "- - -", at: 5), "A thematic break isn't a list")
        XCTAssertNil(MarkdownList.returnAction(in: "* * *", at: 5))
        XCTAssertNil(MarkdownList.returnAction(in: "```\n- Milk\n```", at: 10), "Fenced code isn't a list")
        XCTAssertNil(MarkdownList.returnAction(in: "- Milk", at: 7), "A location past the end is ignored")
    }
}
